import Foundation
import Testing
@testable import ReelCore

let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)

struct RealDebridAuthTests {
    func signedInStore(expiresIn: TimeInterval) -> InMemoryTokenStore {
        let s = InMemoryTokenStore()
        s.setTokens(TokenSet(accessToken: "a0", refreshToken: "r1", expiresAt: fixedNow + expiresIn, clientID: "u1", clientSecret: "s1"), for: "rd.tokens")
        return s
    }

    @Test func signInFlow() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("device/code"), json: #"{"device_code":"DEV","user_code":"ABCD1234","interval":5,"expires_in":600,"verification_url":"https://real-debrid.com/device","direct_verification_url":"https://real-debrid.com/device?code=ABCD1234"}"#)
        mock.on(MockHTTPClient.path("device/credentials"), status: 403, json: #"{"error":"pending"}"#)
        mock.on(MockHTTPClient.path("device/credentials"), status: 403, json: #"{"error":"pending"}"#)
        mock.on(MockHTTPClient.path("device/credentials"), json: #"{"client_id":"u1","client_secret":"s1"}"#)
        mock.on(MockHTTPClient.path("oauth/v2/token", method: "POST"), json: #"{"access_token":"a1","refresh_token":"r1","expires_in":3600}"#)
        let auth = RealDebridAuth(http: mock, store: InMemoryTokenStore(), now: { fixedNow }, sleep: { _ in })
        let prompt = try await auth.startSignIn()
        #expect(prompt.userCode == "ABCD1234")
        try await auth.waitForApproval()
        #expect(await auth.isSignedIn)
        let body = bodyString(try #require(mock.requests.last))
        #expect(body.contains("grant_type=http%3A%2F%2Foauth.net%2Fgrant_type%2Fdevice%2F1.0"))
        #expect(body.contains("client_id=u1"))
        #expect(mock.requests[0].url!.absoluteString.contains("client_id=X245A4XAIBGVM") && mock.requests[0].url!.absoluteString.contains("new_credentials=yes"))
    }

    @Test func expiresWhenNotApproved() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("device/code"), json: #"{"device_code":"DEV","user_code":"X","interval":5,"expires_in":10,"verification_url":"https://real-debrid.com/device"}"#)
        for _ in 0..<5 { mock.on(MockHTTPClient.path("device/credentials"), status: 403, json: "{}") }
        let clock = Box(fixedNow)
        let auth = RealDebridAuth(http: mock, store: InMemoryTokenStore(), now: { clock.value }, sleep: { clock.value += $0 })
        _ = try await auth.startSignIn()
        await #expect(throws: AuthError.expired) { try await auth.waitForApproval() }
    }

    @Test func refreshesBeforeExpiry() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("oauth/v2/token"), json: #"{"access_token":"a2","refresh_token":"r2","expires_in":3600}"#)
        let auth = RealDebridAuth(http: mock, store: signedInStore(expiresIn: 30), now: { fixedNow }, sleep: { _ in })
        #expect(try await auth.accessToken() == "a2")
        #expect(bodyString(mock.requests[0]).contains("code=r1"))
    }

    @Test func validTokenIsReused() async throws {
        let auth = RealDebridAuth(http: MockHTTPClient(), store: signedInStore(expiresIn: 3000), now: { fixedNow }, sleep: { _ in })
        #expect(try await auth.accessToken() == "a0")
    }

    @Test func refreshFailureSignsOut() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("oauth/v2/token"), status: 400, json: #"{"error":"bad_token"}"#)
        let auth = RealDebridAuth(http: mock, store: signedInStore(expiresIn: 3000), now: { fixedNow }, sleep: { _ in })
        await #expect(throws: AuthError.signedOut) { try await auth.refreshAfterUnauthorized() }
        #expect(await auth.isSignedIn == false)
    }
}
