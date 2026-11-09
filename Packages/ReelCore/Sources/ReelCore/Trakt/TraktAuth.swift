import Foundation

/// Trakt device-code sign-in with refresh. Tokens live under "trakt.tokens".
public actor TraktAuth {
    static let base = "https://api.trakt.tv"
    static let storeKey = "trakt.tokens"
    static let redirect = "http://localhost"   // must match the Trakt app's Redirect URI (Trakt now requires a local URL)
    let http: HTTPClient
    let store: TokenStore
    let clientID: String
    let clientSecret: String
    let now: @Sendable () -> Date
    let sleep: @Sendable (TimeInterval) async throws -> Void
    private var pending: (deviceCode: String, prompt: DeviceCodePrompt, started: Date)?
    private var refreshTask: Task<String, Error>?

    public init(http: HTTPClient, store: TokenStore, clientID: String, clientSecret: String,
                now: @escaping @Sendable () -> Date = { Date() },
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.http = http; self.store = store; self.clientID = clientID; self.clientSecret = clientSecret; self.now = now; self.sleep = sleep
    }

    public var isSignedIn: Bool { store.tokens(for: Self.storeKey) != nil }

    func post(_ path: String, _ body: [String: Any]) async throws -> HTTPResponse {
        var r = URLRequest(url: URL(string: Self.base + path)!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await http.send(r)
    }

    public func startSignIn() async throws -> DeviceCodePrompt {
        let r = try await post("/oauth/device/code", ["client_id": clientID])
        guard r.isSuccess, let j = jsonObject(r.body), let device = j["device_code"] as? String, let user = j["user_code"] as? String,
              let verify = (j["verification_url"] as? String).flatMap(URL.init(string:)) else { throw AuthError.denied }
        let prompt = DeviceCodePrompt(userCode: user, verificationURL: verify, directURL: URL(string: "https://trakt.tv/activate/\(user)"),
                                      expiresIn: (j["expires_in"] as? Double) ?? 600, interval: max((j["interval"] as? Double) ?? 5, 1))
        pending = (device, prompt, now())
        return prompt
    }

    public func waitForApproval() async throws {
        guard let pending else { throw AuthError.signedOut }
        var interval = pending.prompt.interval
        let deadline = pending.started + pending.prompt.expiresIn
        while true {
            try Task.checkCancellation()
            if now() >= deadline { self.pending = nil; throw AuthError.expired }
            let r = try await post("/oauth/device/token", withSecret(["code": pending.deviceCode, "client_id": clientID]))
            switch r.status {
            case 200:
                try save(r)
                self.pending = nil
                return
            case 404, 409, 418: self.pending = nil; throw AuthError.denied
            case 410: self.pending = nil; throw AuthError.expired
            case 429: interval += 1
            default: break   // 400 = pending
            }
            try await sleep(interval)
        }
    }

    public func accessToken() async throws -> String {
        guard let t = store.tokens(for: Self.storeKey) else { throw AuthError.signedOut }
        if t.expiresAt - 3600 < now() { return try await refreshAfterUnauthorized() }
        return t.accessToken
    }

    public func refreshAfterUnauthorized() async throws -> String {
        if let refreshTask { return try await refreshTask.value }
        let task = Task { try await self.performRefresh() }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func performRefresh() async throws -> String {
        guard let t = store.tokens(for: Self.storeKey) else { throw AuthError.signedOut }
        let r = try await post("/oauth/token", withSecret(["refresh_token": t.refreshToken, "client_id": clientID,
                                                           "redirect_uri": Self.redirect, "grant_type": "refresh_token"]))
        if r.status == 400 || r.status == 401 || r.status == 403 { await signOut(); throw AuthError.signedOut }
        return try save(r)
    }

    @discardableResult
    private func save(_ r: HTTPResponse) throws -> String {
        guard let j = jsonObject(r.body), let access = j["access_token"] as? String, let refresh = j["refresh_token"] as? String else {
            throw URLError(.badServerResponse)
        }
        let expires = (j["expires_in"] as? Double) ?? 86400 * 7
        store.setTokens(TokenSet(accessToken: access, refreshToken: refresh, expiresAt: now() + expires), for: Self.storeKey)
        return access
    }

    public func signOut() async { store.setTokens(nil, for: Self.storeKey) }

    /// New Trakt apps are public (PKCE) clients with no secret; send one only when the app has it.
    private func withSecret(_ body: [String: Any]) -> [String: Any] {
        var b = body
        if !clientSecret.isEmpty { b["client_secret"] = clientSecret }
        return b
    }
}
