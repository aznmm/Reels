import Foundation
import Testing
@testable import ReelCore

struct TraktAuthTests {
    func auth(_ mock: MockHTTPClient, store: InMemoryTokenStore = InMemoryTokenStore(), clock: Box<Date> = Box(fixedNow), sleeps: SleepRecorder? = nil) -> TraktAuth {
        TraktAuth(http: mock, store: store, clientID: "cid", clientSecret: "csec", now: { clock.value }, sleep: { s in await sleeps?.add(s); clock.value += s })
    }
    static let code = #"{"device_code":"DEV","user_code":"7A3F9C21","verification_url":"https://trakt.tv/activate","expires_in":600,"interval":5}"#

    @Test func deviceFlowPendingThenSuccess() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/oauth/device/code"), json: Self.code)
        mock.on(MockHTTPClient.path("/oauth/device/token"), status: 400, json: "")
        mock.on(MockHTTPClient.path("/oauth/device/token"), status: 400, json: "")
        mock.on(MockHTTPClient.path("/oauth/device/token"), json: #"{"access_token":"ta","refresh_token":"tr","expires_in":604800,"created_at":1800000000}"#)
        let a = auth(mock)
        #expect(try await a.startSignIn().userCode == "7A3F9C21")
        try await a.waitForApproval()
        #expect(await a.isSignedIn)
        #expect(try await a.accessToken() == "ta")
    }

    @Test func noSecretIsNotSent() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/oauth/device/code"), json: Self.code)
        mock.on(MockHTTPClient.path("/oauth/device/token"), json: #"{"access_token":"ta","refresh_token":"tr","expires_in":604800}"#)
        let a = TraktAuth(http: mock, store: InMemoryTokenStore(), clientID: "cid", clientSecret: "", now: { fixedNow }, sleep: { _ in })
        _ = try await a.startSignIn()
        try await a.waitForApproval()
        let body = try #require(jsonObject(mock.requests[1].httpBody!))
        #expect(body["client_secret"] == nil && body["client_id"] as? String == "cid")
    }

    @Test func slowDownAddsSecond() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/oauth/device/code"), json: Self.code)
        mock.on(MockHTTPClient.path("/oauth/device/token"), status: 429, json: "")
        mock.on(MockHTTPClient.path("/oauth/device/token"), json: #"{"access_token":"ta","refresh_token":"tr","expires_in":604800}"#)
        let rec = SleepRecorder()
        let a = auth(mock, sleeps: rec)
        _ = try await a.startSignIn()
        try await a.waitForApproval()
        #expect(await rec.waits == [6])
    }

    @Test func deniedAndExpired() async throws {
        for (status, error) in [(418, AuthError.denied), (410, AuthError.expired)] {
            let mock = MockHTTPClient()
            mock.on(MockHTTPClient.path("/oauth/device/code"), json: Self.code)
            mock.on(MockHTTPClient.path("/oauth/device/token"), status: status, json: "")
            let a = auth(mock)
            _ = try await a.startSignIn()
            await #expect(throws: error) { try await a.waitForApproval() }
        }
    }
}

struct TraktClientTests {
    func signedIn(_ mock: MockHTTPClient, clock: Box<Date> = Box(fixedNow)) -> (TraktClient, InMemoryTokenStore) {
        let store = InMemoryTokenStore()
        store.setTokens(TokenSet(accessToken: "ta", refreshToken: "tr", expiresAt: fixedNow + 86400 * 7), for: "trakt.tokens")
        let auth = TraktAuth(http: mock, store: store, clientID: "cid", clientSecret: "csec", now: { clock.value }, sleep: { _ in })
        return (TraktClient(http: mock, auth: auth, clientID: "cid", log: testLog, now: { clock.value }), store)
    }

    @Test func refreshOn401() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/sync/playback/movies"), status: 401, json: "")
        mock.on(MockHTTPClient.path("/oauth/token"), json: #"{"access_token":"tb","refresh_token":"tr2","expires_in":604800}"#)
        mock.on(MockHTTPClient.path("/sync/playback/movies"), json: try fixtureString("trakt-playback-movies.json"))
        let (c, _) = signedIn(mock)
        #expect(try await c.progress(for: .movie(tmdb: 155, imdb: "tt0468569")) == 35.0)
        #expect(mock.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer tb")
        #expect(mock.requests.last?.value(forHTTPHeaderField: "trakt-api-key") == "cid")
        #expect(mock.requests.last?.value(forHTTPHeaderField: "trakt-api-version") == "2")
        let refresh = try #require(mock.requests.first { $0.url!.path() == "/oauth/token" })
        let body = try #require(jsonObject(refresh.httpBody ?? Data()))
        #expect(body["grant_type"] as? String == "refresh_token" && body["redirect_uri"] as? String == "http://localhost")
    }

    @Test func failedRefreshSignsOut() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/sync/playback/movies"), status: 401, json: "")
        mock.on(MockHTTPClient.path("/oauth/token"), status: 401, json: "")
        let (c, store) = signedIn(mock)
        await #expect(throws: AuthError.signedOut) { try await c.progress(for: .movie(tmdb: 155, imdb: "tt0468569")) }
        #expect(store.data(for: "trakt.tokens") == nil)
    }

    @Test func progressMatchesEpisodeByShowAndNumber() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/sync/playback/episodes"), json: try fixtureString("trakt-playback-episodes.json"))
        let (c, _) = signedIn(mock)
        #expect(try await c.progress(for: .episode(showTmdb: 1396, showImdb: "tt0903747", season: 2, episode: 5)) == 42.5)
    }

    @Test func playbackListCachedFor60s() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/sync/playback/episodes"), json: try fixtureString("trakt-playback-episodes.json"))
        mock.on(MockHTTPClient.path("/sync/playback/episodes"), json: try fixtureString("trakt-playback-episodes.json"))
        let clock = Box(fixedNow)
        let (c, _) = signedIn(mock, clock: clock)
        _ = try await c.progress(for: .episode(showTmdb: 1396, showImdb: "tt0903747", season: 2, episode: 5))
        _ = try await c.progress(for: .episode(showTmdb: 1396, showImdb: "tt0903747", season: 2, episode: 6))
        #expect(mock.requests.count == 1)
        clock.value = fixedNow + 61
        _ = try await c.progress(for: .episode(showTmdb: 999, showImdb: "tt9", season: 2, episode: 5))
        #expect(mock.requests.count == 2)
    }

    @Test func scrobbleBodies() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/scrobble/start"), status: 201, json: "{}")
        mock.on(MockHTTPClient.path("/scrobble/stop"), status: 201, json: "{}")
        let (c, _) = signedIn(mock)
        try await c.scrobble(.start, media: .movie(tmdb: 155, imdb: "tt0468569"), progress: 12.5)
        try await c.scrobble(.stop, media: .episode(showTmdb: 1396, showImdb: "tt0903747", season: 2, episode: 5), progress: 90)
        let movie = try #require(jsonObject(mock.requests[0].httpBody!))
        #expect(NSDictionary(dictionary: movie).isEqual(to: ["movie": ["ids": ["tmdb": 155]], "progress": 12.5]))
        let ep = try #require(jsonObject(mock.requests[1].httpBody!))
        #expect(NSDictionary(dictionary: ep).isEqual(to: ["show": ["ids": ["tmdb": 1396]], "episode": ["season": 2, "number": 5], "progress": 90]))
    }

    @Test func scrobble409IsSuccess() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/scrobble/stop"), status: 409, json: "{}")
        let (c, _) = signedIn(mock)
        try await c.scrobble(.stop, media: .movie(tmdb: 155, imdb: "tt0468569"), progress: 95)
    }

    @Test func showProgressNext() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/shows/tt0903747/progress/watched"), json: try fixtureString("trakt-show-progress.json"))
        let (c, _) = signedIn(mock)
        let p = try await c.showProgress(imdbID: "tt0903747")
        #expect(p.next == EpisodeKey(season: 2, episode: 6))
        #expect(p.completed.contains(EpisodeKey(season: 2, episode: 5)) && !p.completed.contains(EpisodeKey(season: 2, episode: 6)))
    }

    @Test func usernameFromSettings() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/users/settings"), json: #"{"user":{"username":"azan_mahmood_35d566","name":""}}"#)
        let (c, _) = signedIn(mock)
        #expect(try await c.username() == "azan_mahmood_35d566")
    }

    @Test func watchlistToggle() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/sync/watchlist/movies"), json: #"[{"movie":{"ids":{"tmdb":155}}}]"#)
        mock.on(MockHTTPClient.path("/sync/watchlist/remove"), json: "{}")
        let (c, _) = signedIn(mock)
        #expect(try await c.isOnWatchlist(.movie, tmdb: 155))
        try await c.setWatchlist(.movie, tmdb: 155, on: false)
        let body = try #require(jsonObject(mock.requests[1].httpBody!))
        #expect(NSDictionary(dictionary: body).isEqual(to: ["movies": [["ids": ["tmdb": 155]]]]))
    }
}

struct SegmentClientTests {
    let ep = MediaRef.episode(showTmdb: 1396, showImdb: "tt0903747", season: 2, episode: 5)

    @Test func mergesFirstNonEmptyPerField() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("api.introdb.app/segments"), json: #"{"intro":{"start_sec":60,"end_sec":95},"recap":[],"outro":null}"#)
        mock.on(MockHTTPClient.path("api.theintrodb.org/v4/media"), json: #"{"intro":[{"start_ms":1000,"end_ms":2000}],"recap":[{"start_ms":0,"end_ms":45000}],"credits":[{"start_ms":2700000}]}"#)
        let s = await SegmentClient(http: mock, log: testLog).segments(for: ep)
        #expect(s.intro == 60...95)
        #expect(s.recaps == [0...45])
        #expect(s.creditsStart == 2700)
        let q = mock.requests[0].url!.query() ?? ""
        #expect(q.contains("imdb_id=tt0903747") && q.contains("tmdb_id=1396") && q.contains("season=2") && q.contains("episode=5"))
    }

    @Test func rejectsLongOrBackwardsSegments() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("api.introdb.app"), json: #"{"intro":{"start_sec":10,"end_sec":1900}}"#)
        mock.on(MockHTTPClient.path("api.theintrodb.org"), status: 404, json: "")
        let s = await SegmentClient(http: mock, log: testLog).segments(for: ep)
        #expect(s.intro == nil && s.recaps.isEmpty && s.creditsStart == nil)
    }
}
