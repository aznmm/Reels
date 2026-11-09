import Foundation

/// Real-Debrid open-source device sign-in (client X245A4XAIBGVM, new_credentials=yes).
public actor RealDebridAuth {
    static let clientID = "X245A4XAIBGVM"
    static let oauth = "https://api.real-debrid.com/oauth/v2/"
    static let grantType = "http://oauth.net/grant_type/device/1.0"
    static let storeKey = "rd.tokens"

    let http: HTTPClient
    let store: TokenStore
    let now: @Sendable () -> Date
    let sleep: @Sendable (TimeInterval) async throws -> Void
    private var pending: (deviceCode: String, prompt: DeviceCodePrompt, started: Date)?
    private var refreshTask: Task<String, Error>?

    public init(http: HTTPClient, store: TokenStore, now: @escaping @Sendable () -> Date = { Date() },
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.http = http; self.store = store; self.now = now; self.sleep = sleep
    }

    public var isSignedIn: Bool { store.tokens(for: Self.storeKey) != nil }

    public func startSignIn() async throws -> DeviceCodePrompt {
        let url = URL(string: Self.oauth + "device/code?client_id=\(Self.clientID)&new_credentials=yes")!
        let r = try await http.send(URLRequest(url: url))
        guard r.isSuccess, let j = jsonObject(r.body), let device = j["device_code"] as? String,
              let user = j["user_code"] as? String,
              let verify = (j["verification_url"] as? String).flatMap(URL.init(string:)) else { throw AuthError.denied }
        let prompt = DeviceCodePrompt(userCode: user, verificationURL: verify,
                                      directURL: (j["direct_verification_url"] as? String).flatMap(URL.init(string:)),
                                      expiresIn: (j["expires_in"] as? Double) ?? 600, interval: max((j["interval"] as? Double) ?? 5, 1))
        pending = (device, prompt, now())
        return prompt
    }

    public func waitForApproval() async throws {
        guard let pending else { throw AuthError.signedOut }
        let deadline = pending.started + pending.prompt.expiresIn
        while true {
            try Task.checkCancellation()
            if now() >= deadline { self.pending = nil; throw AuthError.expired }
            let url = URL(string: Self.oauth + "device/credentials?client_id=\(Self.clientID)&code=\(pending.deviceCode)")!
            if let r = try? await http.send(URLRequest(url: url)), r.isSuccess, let j = jsonObject(r.body),
               let id = j["client_id"] as? String, let secret = j["client_secret"] as? String {
                try await exchange(clientID: id, secret: secret, code: pending.deviceCode)
                self.pending = nil
                return
            }
            try await sleep(pending.prompt.interval)
        }
    }

    public func accessToken() async throws -> String {
        guard let t = store.tokens(for: Self.storeKey) else { throw AuthError.signedOut }
        if t.expiresAt - 60 < now() { return try await refresh() }
        return t.accessToken
    }

    public func refreshAfterUnauthorized() async throws -> String { try await refresh() }

    public func signOut() async { store.setTokens(nil, for: Self.storeKey) }

    private func refresh() async throws -> String {
        if let refreshTask { return try await refreshTask.value }
        let task = Task { try await self.performRefresh() }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func performRefresh() async throws -> String {
        guard let t = store.tokens(for: Self.storeKey), let id = t.clientID, let secret = t.clientSecret else {
            throw AuthError.signedOut
        }
        do {
            return try await exchange(clientID: id, secret: secret, code: t.refreshToken)
        } catch AuthError.denied {
            await signOut()
            throw AuthError.signedOut
        }
    }

    @discardableResult
    private func exchange(clientID: String, secret: String, code: String) async throws -> String {
        let req = formRequest(URL(string: Self.oauth + "token")!, [
            ("client_id", clientID), ("client_secret", secret), ("code", code), ("grant_type", Self.grantType)])
        let r = try await http.send(req)
        if r.status == 400 || r.status == 401 || r.status == 403 { throw AuthError.denied }
        guard r.isSuccess, let j = jsonObject(r.body), let access = j["access_token"] as? String,
              let refresh = j["refresh_token"] as? String else { throw URLError(.badServerResponse) }
        let expires = (j["expires_in"] as? Double) ?? 3600
        store.setTokens(TokenSet(accessToken: access, refreshToken: refresh, expiresAt: now() + expires,
                                 clientID: clientID, clientSecret: secret), for: Self.storeKey)
        return access
    }
}
