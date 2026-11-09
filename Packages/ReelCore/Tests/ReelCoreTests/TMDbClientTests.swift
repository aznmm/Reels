import Foundation
import Testing
@testable import ReelCore

func tempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

struct ResponseCacheTests {
    @Test func cacheExpiresAfterTTL() {
        let clock = Box(fixedNow)
        let cache = ResponseCache(directory: tempDir(), ttl: 3 * 3600, now: { clock.value })
        cache.store(Data("v".utf8), for: "https://x/a?b=1")
        clock.value = fixedNow + 2 * 3600
        #expect(cache.data(for: "https://x/a?b=1") == Data("v".utf8))
        clock.value = fixedNow + 4 * 3600
        #expect(cache.data(for: "https://x/a?b=1") == nil)
    }
}

struct TMDbClientTests {
    func client(_ mock: MockHTTPClient) -> TMDbClient {
        TMDbClient(http: mock, token: "test-token", cache: ResponseCache(directory: tempDir()), log: testLog)
    }

    @Test func searchPutsTheWellKnownTitleFirst() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/search/multi"), json: #"{"results":[{"id":1,"media_type":"movie","title":"Phantom of the Office","vote_count":3,"popularity":0.5,"poster_path":"/a.jpg"},{"id":2,"media_type":"tv","name":"The Office","vote_count":12,"popularity":2,"poster_path":"/b.jpg"},{"id":2316,"media_type":"tv","name":"The Office","vote_count":4500,"popularity":300,"poster_path":"/c.jpg"},{"id":9,"media_type":"tv","name":"The Office","vote_count":0,"popularity":0.1}]}"#)
        let ids = try await client(mock).search("the office").map(\.id)
        #expect(ids == [2316, 2, 1, 9])
    }

    @Test func searchDropsPeople() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/search/multi"), json: try fixtureString("tmdb-search.json"))
        let items = try await client(mock).search("dark knight")
        #expect(items.map(\.kind) == [.movie, .show])
        #expect(items[0].year == 2008 && items[1].title == "Breaking Bad")
        #expect(mock.requests[0].url!.absoluteString.contains("query=dark%20knight"))
    }

    @Test func movieDetails() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/movie/155"), json: try fixtureString("tmdb-movie.json"))
        let m = try await client(mock).movie(155)
        #expect(m.imdbID == "tt0468569" && m.runtimeMinutes == 152 && m.genres == ["Drama", "Action"])
    }

    @Test func showDetails() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/tv/1396"), json: try fixtureString("tmdb-tv.json"))
        let s = try await client(mock).show(1396)
        #expect(s.imdbID == "tt0903747")
        #expect(s.seasons.map(\.number) == [1, 2, 0])
        #expect(s.episodeRuntimeMinutes == 47)
        #expect(mock.requests[0].url!.absoluteString.contains("append_to_response=external_ids"))
    }

    @Test func seasonEpisodes() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/tv/1396/season/2"), json: try fixtureString("tmdb-season.json"))
        let eps = try await client(mock).season(show: 1396, number: 2)
        #expect(eps.map(\.number) == [1, 2] && eps[1].stillPath == nil && eps[0].runtimeMinutes == 47)
        #expect(eps[0].airDate == Date(timeIntervalSince1970: 1_236_470_400) && eps[1].airDate == nil)   // 2009-03-08 UTC; L4b needs it
    }

    @Test func sendsBearerToken() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/movie/155"), json: try fixtureString("tmdb-movie.json"))
        _ = try await client(mock).movie(155)
        #expect(mock.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
    }

    @Test func secondCallUsesCache() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/movie/155"), json: try fixtureString("tmdb-movie.json"))
        let c = client(mock)
        _ = try await c.movie(155)
        _ = try await c.movie(155)
        #expect(mock.requests.count == 1)
    }

    @Test func imageURL() {
        #expect(TMDbClient.imageURL("/a.jpg", size: .poster).absoluteString == "https://image.tmdb.org/t/p/w342/a.jpg")
    }

    // Title page "like Apple TV" (2026-11-09): logo, rating, cast & crew, more like this, information.
    @Test func movieExtras() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/movie/1368337"), json: try fixtureString("tmdb-movie-full.json"))
        let m = try await client(mock).movie(1368337)
        let x = m.extras
        #expect(x.logoPath == "/en.png")                       // English, and never an SVG
        #expect(x.certification == "PG-13")                    // US first, skipping empty ones
        #expect(x.cast.map(\.name) == ["Matt Damon", "Tom Holland"] && x.cast.first?.role == "Odysseus")
        #expect(x.crew == [Person(id: 9, name: "Christopher Nolan", role: "Director", profilePath: "/cn.jpg")])
        #expect(x.related.map(\.title) == ["Inception", "Interstellar"])   // no self, no duplicates, posters only
        let info = Dictionary(uniqueKeysWithValues: x.info.map { ($0.label, $0.value) })
        #expect(info["Released"] == "Jul 17, 2026")
        #expect(info["Run Time"] == "2 hr 53 min")
        #expect(info["Rated"] == "PG-13")
        #expect(info["Director"] == "Christopher Nolan")
        #expect(info["Studio"] == "Syncopy, Universal Pictures")
        #expect(info["Region of Origin"] == "United Kingdom, United States")
        #expect(info["Original Audio"] == "English")
        #expect(info["Genre"] == "Adventure, Action")
    }

    @Test func showExtras() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/tv/302074"), json: try fixtureString("tmdb-tv-full.json"))
        let s = try await client(mock).show(302074)
        #expect(s.extras.certification == "TV-14")
        #expect(s.extras.crew.first?.role == "Creator")
        #expect(s.extras.related.first?.kind == .show)
        let info = Dictionary(uniqueKeysWithValues: s.extras.info.map { ($0.label, $0.value) })
        #expect(info["First Aired"] == "Mar 1, 2025")
        #expect(info["Status"] == "Returning Series")
        #expect(info["Seasons"] == "2 seasons, 20 episodes")
        #expect(info["Network"] == "ABC")
        #expect(info["Created By"] == "Haley Harris")
    }

    @Test func personCreditsBestKnownFirst() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/person/9/combined_credits"), json: try fixtureString("tmdb-person-credits.json"))
        let items = try await client(mock).personCredits(9)
        #expect(items.map(\.title) == ["Big Film", "Directed One", "A Show", "Small Film"])
        #expect(items.first { $0.title == "A Show" }?.kind == .show)
    }
}
