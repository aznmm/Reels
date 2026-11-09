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
}
