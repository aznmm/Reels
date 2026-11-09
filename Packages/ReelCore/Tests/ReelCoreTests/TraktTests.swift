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

    @Test func pauseIsSentAsStopBecauseTraktRemovedPause() async throws {   // on-TV log: pause → HTTP 422
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/scrobble/stop"), status: 201, json: "{}")
        let (c, _) = signedIn(mock)
        try await c.scrobble(.pause, media: .movie(tmdb: 155, imdb: "tt0468569"), progress: 40)
        #expect(mock.requests.count == 1)
        #expect(mock.requests[0].url!.path.hasSuffix("/scrobble/stop"))
        let body = try #require(jsonObject(mock.requests[0].httpBody!))
        #expect(body["progress"] as? Double == 40)
    }

    @Test func tooLittleWatchedToSaveIsNotAnError() async throws {   // stop has a minimum progress: 0.2% → 422
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/scrobble/stop"), status: 422, json: "{}")
        mock.on(MockHTTPClient.path("/scrobble/stop"), status: 422, json: "{}")
        let (c, _) = signedIn(mock)
        try await c.scrobble(.pause, media: .movie(tmdb: 155, imdb: "tt0468569"), progress: 0.1)
        try await c.scrobble(.stop, media: .movie(tmdb: 155, imdb: "tt0468569"), progress: 0.2)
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

struct TraktRowsTests {
    func client(_ mock: MockHTTPClient) -> TraktClient { TraktClientTests().signedIn(mock).0 }

    @Test func continueEntriesFromPlayback() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/sync/playback/movies"), json: try fixtureString("trakt-playback-movies.json"))
        mock.on(MockHTTPClient.path("/sync/playback/episodes"), json: #"[{"progress":41.5,"paused_at":"2026-11-08T01:00:00.000Z","type":"episode","episode":{"season":2,"number":7,"ids":{"tmdb":9}},"show":{"title":"Severance","ids":{"tmdb":95396,"imdb":"tt11280740"}}},{"progress":0.4,"paused_at":"2026-11-08T02:00:00.000Z","type":"episode","episode":{"season":1,"number":1},"show":{"ids":{"tmdb":1,"imdb":"tt1"}}}]"#)
        let c = client(mock)
        let movies = try await c.continueMovies()
        #expect(movies.map(\.media) == [.movie(tmdb: 155, imdb: "tt0468569")])
        #expect(movies.first?.progress == 35.0)
        let eps = try await c.partwayEpisodes()
        #expect(eps.map(\.media) == [.episode(showTmdb: 95396, showImdb: "tt11280740", season: 2, episode: 7)])   // under 1% dropped
        #expect(eps.first?.showOrMovieTmdb == 95396 && eps.first?.kind == .show)
    }

    @Test func aMovieSavedTwiceIsOneCard() async throws {   // on the TV: a blank gap in Continue Watching Movies
        let mock = MockHTTPClient()
        let row = { (p: Double, at: String, tmdb: Int) in #"{"progress":\#(p),"paused_at":"\#(at)","type":"movie","movie":{"ids":{"tmdb":\#(tmdb),"imdb":"tt\#(tmdb)"}}}"# }
        mock.on(MockHTTPClient.path("/sync/playback/movies"), json: "[\(row(20, "2026-11-01T00:00:00.000Z", 7)),\(row(60, "2026-11-08T00:00:00.000Z", 7)),\(row(30, "2026-11-05T00:00:00.000Z", 8))]")
        let movies = try await client(mock).continueMovies()
        #expect(movies.map(\.id) == ["m7", "m8"])
        #expect(movies.first?.progress == 60)   // the latest spot wins (Kodi and Reel each saved one)
    }

    @Test func nextEpisodesFromRecentShows() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/sync/watched/shows"), json: #"[{"last_watched_at":"2026-11-01T00:00:00.000Z","show":{"ids":{"tmdb":1,"imdb":"tt1"}}},{"last_watched_at":"2026-11-07T00:00:00.000Z","show":{"ids":{"tmdb":2,"imdb":"tt2"}}}]"#)
        mock.on(MockHTTPClient.path("/shows/tt2/progress"), json: #"{"seasons":[],"next_episode":{"season":3,"number":1}}"#)
        mock.on(MockHTTPClient.path("/shows/tt1/progress"), json: #"{"seasons":[],"next_episode":null}"#)
        let next = try await client(mock).nextEpisodes()
        #expect(next.map(\.media) == [.episode(showTmdb: 2, showImdb: "tt2", season: 3, episode: 1)])
        #expect(next.first?.progress == nil)
    }

    @Test func watchedShowsCountAiredAndSeenEpisodes() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/sync/watched/shows"), json: #"[{"last_watched_at":"2026-06-01T00:00:00.000Z","show":{"aired_episodes":28,"ids":{"tmdb":1,"imdb":"tt1"}},"seasons":[{"number":0,"episodes":[{"number":1}]},{"number":1,"episodes":[{"number":1},{"number":2}]},{"number":2,"episodes":[{"number":1}]}]},{"show":{"ids":{"tmdb":2}}}]"#)
        mock.on(MockHTTPClient.path("/users/hidden/progress_watched"), json: #"[{"type":"show","show":{"ids":{"tmdb":5,"imdb":"tt5"}}}]"#)
        let c = client(mock)
        let shows = try await c.watchedShows()
        #expect(shows.map(\.tmdb) == [1])                  // a show without an IMDb id can't be played: skipped
        #expect(shows.first?.airedEpisodes == 28)
        #expect(shows.first?.watchedEpisodes == 3)          // specials (season 0) don't count
        #expect(try await c.hiddenShows() == [5])
    }

    @Test func recommendationsAndWatchedIDs() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/recommendations/movies"), json: #"[{"title":"A","ids":{"tmdb":11}},{"title":"B","ids":{"tmdb":12}}]"#)
        mock.on(MockHTTPClient.path("/sync/watched/movies"), json: #"[{"movie":{"ids":{"tmdb":155}}}]"#)
        let c = client(mock)
        #expect(try await c.recommendations(.movie) == [11, 12])
        #expect(try await c.watchedIDs(.movie) == [155])
    }
}

struct MarkWatchedTests {
    @Test func markWatchedClearsPausedSpot() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/sync/history", method: "POST"), status: 201, json: "{}")
        mock.on(MockHTTPClient.path("/sync/playback/movies"), json: try fixtureString("trakt-playback-movies.json"))
        mock.on(MockHTTPClient.path("/sync/playback/21", method: "DELETE"), status: 204, json: "")
        let c = TraktClientTests().signedIn(mock).0
        try await c.markWatched(.movie(tmdb: 155, imdb: "tt0468569"))
        #expect(mock.requests.contains { $0.httpMethod == "DELETE" && $0.url!.path() == "/sync/playback/21" })
    }
}
