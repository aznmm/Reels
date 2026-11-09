import Foundation
import Testing
@testable import ReelCore

enum RD {
    static let added = #"{"id":"T1","uri":"https://real-debrid.com/torrents/info/T1"}"#
    static let waiting = #"{"id":"T1","status":"waiting_files_selection","files":[{"id":1,"path":"/Movie/sample.mkv","bytes":50000000,"selected":0},{"id":2,"path":"/Movie/Movie.2160p.mkv","bytes":20000000000,"selected":0},{"id":3,"path":"/Movie/Movie.nfo","bytes":1000,"selected":0}],"links":[]}"#
    static let downloaded = #"{"id":"T1","status":"downloaded","files":[{"id":2,"path":"/Movie/Movie.2160p.mkv","bytes":20000000000,"selected":1}],"links":["https://real-debrid.com/d/ABC"]}"#
    static let queued = #"{"id":"T1","status":"queued","files":[],"links":[]}"#
    static let downloading = #"{"id":"T1","status":"downloading","files":[],"links":[]}"#
    static let unrestrict = #"{"download":"https://cdn.real-debrid.com/d/ABC/Movie.2160p.mkv","filename":"Movie.2160p.mkv"}"#
}

struct RealDebridClientTests {
    let candidate = SourceCandidate(infoHash: String(repeating: "a", count: 40), fileName: nil, releaseName: "Movie.2160p",
                                    sizeBytes: nil, seeders: 10, resolutionHint: nil, provider: "test")

    func client(_ mock: MockHTTPClient, expiresIn: TimeInterval = 3000, accountList: String? = nil) -> RealDebridClient {
        let store = InMemoryTokenStore()
        store.setTokens(TokenSet(accessToken: "a0", refreshToken: "r1", expiresAt: fixedNow + expiresIn, clientID: "u1", clientSecret: "s1"), for: "rd.tokens")
        let auth = RealDebridAuth(http: mock, store: store, now: { fixedNow }, sleep: { _ in })
        mock.on(MockHTTPClient.path("rest/1.0/torrents?"), json: accountList ?? "[]")   // the account's torrent list, read before adding
        return RealDebridClient(http: mock, auth: auth, log: testLog, pollDelay: 0, sleep: { _ in })
    }

    @Test func readyAfterSelectingFile() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("addMagnet"), status: 201, json: RD.added)
        mock.on(MockHTTPClient.path("torrents/info/T1"), json: RD.waiting)
        mock.on(MockHTTPClient.path("selectFiles/T1"), status: 204, json: "")
        mock.on(MockHTTPClient.path("torrents/info/T1"), json: RD.downloaded)
        mock.on(MockHTTPClient.path("unrestrict/link"), json: RD.unrestrict)
        let result = try await client(mock).resolve(candidate, for: .movie(tmdb: 1, imdb: "tt1"))
        guard case let .ready(stream) = result else { Issue.record("not ready"); return }
        #expect(stream.url.absoluteString == "https://cdn.real-debrid.com/d/ABC/Movie.2160p.mkv")
        #expect(stream.torrentID == "T1")
        let select = try #require(mock.requests.first { $0.url!.absoluteString.contains("selectFiles") })
        #expect(bodyString(select) == "files=2")
        #expect(mock.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer a0")
    }

    @Test func transientQueuedStillReady() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("addMagnet"), status: 201, json: RD.added)
        mock.on(MockHTTPClient.path("torrents/info/T1"), json: RD.waiting)
        mock.on(MockHTTPClient.path("selectFiles/T1"), status: 204, json: "")
        mock.on(MockHTTPClient.path("torrents/info/T1"), json: RD.queued)
        mock.on(MockHTTPClient.path("torrents/info/T1"), json: RD.downloaded)
        mock.on(MockHTTPClient.path("unrestrict/link"), json: RD.unrestrict)
        let result = try await client(mock).resolve(candidate, for: .movie(tmdb: 1, imdb: "tt1"))
        guard case .ready = result else { Issue.record("not ready"); return }
        #expect(!mock.requests.contains { $0.httpMethod == "DELETE" })
    }

    @Test func notReadyIsDeleted() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("addMagnet"), status: 201, json: RD.added)
        mock.on(MockHTTPClient.path("torrents/info/T1"), json: RD.waiting)
        mock.on(MockHTTPClient.path("selectFiles/T1"), status: 204, json: "")
        for _ in 0..<4 { mock.on(MockHTTPClient.path("torrents/info/T1"), json: RD.downloading) }
        mock.on(MockHTTPClient.path("torrents/delete/T1", method: "DELETE"), status: 204, json: "")
        let result = try await client(mock).resolve(candidate, for: .movie(tmdb: 1, imdb: "tt1"))
        #expect(result == .notReady)
        #expect(mock.requests.contains { $0.httpMethod == "DELETE" && $0.url!.absoluteString.hasSuffix("torrents/delete/T1") })
    }

    @Test func cancelledTransportStillDeletesTheTorrent() async throws {   // final review F1
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("addMagnet"), status: 201, json: RD.added)
        mock.on(MockHTTPClient.path("torrents/info/T1"), error: URLError(.cancelled))   // what URLSession throws on Back
        mock.on(MockHTTPClient.path("torrents/delete/T1", method: "DELETE"), status: 204, json: "")
        await #expect(throws: (any Error).self) { try await client(mock).resolve(candidate, for: .movie(tmdb: 1, imdb: "tt1")) }
        #expect(mock.requests.contains { $0.httpMethod == "DELETE" && $0.url!.absoluteString.hasSuffix("torrents/delete/T1") })
    }

    @Test func usesTheTorrentAlreadyInTheAccount() async throws {   // on the TV: Real-Debrid answers 451 to re-adding a blocked file
        let hash = String(repeating: "a", count: 40)
        let mock = MockHTTPClient()
        let pack = #"{"id":"OLD","status":"downloaded","files":[{"id":1,"path":"/Show/Show.S02E04.1080p.mkv","bytes":900000000,"selected":1},{"id":2,"path":"/Show/Show.S02E05.1080p.mkv","bytes":900000000,"selected":1},{"id":3,"path":"/Show/Show.S02E06.1080p.mkv","bytes":900000000,"selected":0}],"links":["https://real-debrid.com/d/E4","https://real-debrid.com/d/E5"]}"#
        mock.on(MockHTTPClient.path("torrents/info/OLD"), json: pack)
        mock.on(MockHTTPClient.path("unrestrict/link"), json: #"{"download":"https://cdn/E5.mkv","filename":"Show.S02E05.1080p.mkv"}"#)
        let c = client(mock, accountList: #"[{"id":"OLD","hash":"\#(hash.uppercased())","status":"downloaded"}]"#)
        let result = try await c.resolve(candidate, for: .episode(showTmdb: 1, showImdb: "tt1", season: 2, episode: 5))
        guard case let .ready(stream) = result else { Issue.record("not ready"); return }
        #expect(stream.torrentID == "OLD" && stream.fromAccount)
        #expect(bodyString(try #require(mock.requests.first { $0.url!.path.hasSuffix("unrestrict/link") })) .contains("E5"))
        #expect(!mock.requests.contains { $0.url!.absoluteString.contains("addMagnet") })
    }

    @Test func blockedFileIsReportedAsBlocked() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("addMagnet"), status: 451, json: #"{"error":"infringing_file","error_code":35}"#)
        #expect(try await client(mock).resolve(candidate, for: .movie(tmdb: 1, imdb: "tt1")) == .blocked)
    }

    @Test func aRefusedFileIsNotAskedForAgain() async throws {   // on the TV: 20 refusals took 39 s, slowed by rate limits
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("addMagnet"), status: 451, json: #"{"error":"infringing_file","error_code":35}"#)
        let rd = client(mock)
        _ = try await rd.resolve(candidate, for: .movie(tmdb: 1, imdb: "tt1"))
        #expect(try await rd.resolve(candidate, for: .movie(tmdb: 1, imdb: "tt1")) == .blocked)
        #expect(mock.requests.filter { $0.url?.path.contains("addMagnet") == true }.count == 1)
    }

    @Test func noMatchingEpisodeFileIsDeleted() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("addMagnet"), status: 201, json: RD.added)
        mock.on(MockHTTPClient.path("torrents/info/T1"), json: RD.waiting)
        mock.on(MockHTTPClient.path("torrents/delete/T1", method: "DELETE"), status: 204, json: "")
        let result = try await client(mock).resolve(candidate, for: .episode(showTmdb: 1, showImdb: "tt1", season: 3, episode: 4))
        #expect(result == .notReady)
        #expect(mock.requests.contains { $0.httpMethod == "DELETE" })
    }

    @Test func retriesOnceOn401() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("addMagnet"), status: 401, json: #"{"error":"bad_token"}"#)
        mock.on(MockHTTPClient.path("oauth/v2/token"), json: #"{"access_token":"a2","refresh_token":"r2","expires_in":3600}"#)
        mock.on(MockHTTPClient.path("addMagnet"), status: 201, json: RD.added)
        mock.on(MockHTTPClient.path("torrents/info/T1"), json: RD.downloaded)
        mock.on(MockHTTPClient.path("unrestrict/link"), json: RD.unrestrict)
        let result = try await client(mock).resolve(candidate, for: .movie(tmdb: 1, imdb: "tt1"))
        guard case .ready = result else { Issue.record("not ready"); return }
        let second = mock.requests.filter { $0.url!.absoluteString.contains("addMagnet") }.last
        #expect(second?.value(forHTTPHeaderField: "Authorization") == "Bearer a2")
    }

    @Test func premiumExpiredOn403() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("addMagnet"), status: 403, json: #"{"error":"permission_denied"}"#)
        mock.on(MockHTTPClient.path("rest/1.0/user"), json: #"{"username":"az","type":"free","expiration":null}"#)
        await #expect(throws: DebridError.premiumExpired) {
            try await client(mock).resolve(candidate, for: .movie(tmdb: 1, imdb: "tt1"))
        }
    }

    @Test func accountParsesPremium() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("rest/1.0/user"), json: #"{"username":"az","type":"premium","expiration":"2027-01-05T10:00:00.000Z"}"#)
        let a = try await client(mock).account()
        #expect(a.username == "az" && a.isPremium && a.premiumUntil != nil)
    }
}
