import Foundation
import Testing
@testable import ReelCore

let testLog = AppLog(fileURL: FileManager.default.temporaryDirectory.appending(path: "reel-test.log"))

struct TorrentioProviderTests {
    @Test func buildsMovieAndEpisodeURLs() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/stream/"), json: #"{"streams":[]}"#)
        mock.on(MockHTTPClient.path("/stream/"), json: #"{"streams":[]}"#)
        let p = TorrentioProvider(http: mock, log: testLog)
        _ = try await p.candidates(for: .movie(tmdb: 155, imdb: "tt0468569"))
        _ = try await p.candidates(for: .episode(showTmdb: 1396, showImdb: "tt0903747", season: 2, episode: 5))
        #expect(mock.requests.map { $0.url!.absoluteString } == [
            "https://torrentio.strem.fun/stream/movie/tt0468569.json",
            "https://torrentio.strem.fun/stream/series/tt0903747:2:5.json"])
    }

    @Test func parsesFixture() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/stream/"), json: try fixtureString("torrentio-movie.json"))
        let c = try await TorrentioProvider(http: mock, log: testLog).candidates(for: .movie(tmdb: 155, imdb: "tt0468569"))
        #expect(c.count == 8)
        let first = try #require(c.first)
        #expect(first.infoHash.count == 40 && first.infoHash == first.infoHash.lowercased())
        #expect((first.seeders ?? 0) > 0)
        #expect((first.sizeBytes ?? 0) > 1_000_000_000)
        #expect(!first.releaseName.contains("\n"))
        #expect(first.resolutionHint == .r2160)
        #expect(first.fileName?.hasSuffix(".mkv") == true)
        #expect(first.provider == "torrentio")
    }

    @Test func emptyStreamsIsEmptyNotError() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/stream/"), json: #"{"streams":[]}"#)
        #expect(try await TorrentioProvider(http: mock, log: testLog).candidates(for: .movie(tmdb: 1, imdb: "tt1")).isEmpty)
    }

    @Test func htmlOr5xxIsUnavailable() async throws {
        let mock = MockHTTPClient()
        mock.on(MockHTTPClient.path("/stream/"), json: "<html>Bad gateway</html>")
        mock.on(MockHTTPClient.path("/stream/"), status: 503, json: "")
        mock.on(MockHTTPClient.path("/stream/"), error: URLError(.timedOut))
        let p = TorrentioProvider(http: mock, log: testLog)
        for _ in 0..<3 {
            await #expect(throws: SourceError.unavailable) { try await p.candidates(for: .movie(tmdb: 1, imdb: "tt1")) }
        }
    }

    @Test func parsesSizeUnits() {
        #expect(TorrentioProvider.parseSize("👤 3 💾 700 MB ⚙️ x") == 700_000_000)
        #expect(TorrentioProvider.parseSize("💾 15.3 GB") == 15_300_000_000)
        #expect(TorrentioProvider.parseSeeders("👤 1,234 💾") == 1234)
    }
}
