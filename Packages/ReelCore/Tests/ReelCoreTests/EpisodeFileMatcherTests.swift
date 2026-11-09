import Testing
@testable import ReelCore

func files(_ paths: [String], bytes: [Int64]? = nil) -> [DebridFile] {
    paths.enumerated().map { DebridFile(id: $0.offset + 1, path: "/" + $0.element, bytes: bytes?[$0.offset] ?? 1_000_000_000) }
}
func ep(_ s: Int, _ e: Int) -> MediaRef { .episode(showTmdb: 1, showImdb: "tt1", season: s, episode: e) }
let movie = MediaRef.movie(tmdb: 1, imdb: "tt1")

struct EpisodeFileMatcherTests {
    @Test func moviePicksLargestNonSample() {
        let f = files(["Movie/Sample/movie-sample.mkv", "Movie/movie.mkv", "Movie/movie.nfo", "Movie/Trailer.mp4"], bytes: [9_000_000_000, 8_000_000_000, 10_000_000_000, 9_500_000_000])
        #expect(EpisodeFileMatcher.pick(f, for: movie, preferredFileName: nil)?.path == "/Movie/movie.mkv")
    }
    @Test func preferredFileNameWins() {
        let f = files(["A/big.mkv", "A/wanted.mkv"], bytes: [9, 1])
        #expect(EpisodeFileMatcher.pick(f, for: movie, preferredFileName: "wanted.mkv")?.path == "/A/wanted.mkv")
    }
    @Test func episodeStandard() {
        let f = files((1...10).map { "Show.S02.1080p/Show.S02E\(String(format: "%02d", $0)).1080p.mkv" })
        #expect(EpisodeFileMatcher.pick(f, for: ep(2, 5), preferredFileName: nil)?.path == "/Show.S02.1080p/Show.S02E05.1080p.mkv")
    }
    @Test func episodeNotConfusedWithE12orE20() {
        let f = files(["S/Show.S01E12.mkv", "S/Show.S01E20.mkv", "S/Show.S01E02.mkv"])
        #expect(EpisodeFileMatcher.pick(f, for: ep(1, 2), preferredFileName: nil)?.path == "/S/Show.S01E02.mkv")
        #expect(EpisodeFileMatcher.pick(files(["S/Show.S01E10.mkv", "S/Show.S01E11.mkv"]), for: ep(1, 1), preferredFileName: nil) == nil)
    }
    @Test func multiEpisodeCountsForBoth() {
        let f = files(["Show.S01E01E02.mkv"])
        #expect(EpisodeFileMatcher.pick(f, for: ep(1, 1), preferredFileName: nil) != nil)
        #expect(EpisodeFileMatcher.pick(f, for: ep(1, 2), preferredFileName: nil) != nil)
        #expect(EpisodeFileMatcher.pick(files(["Show.S01E03-E04.mkv"]), for: ep(1, 4), preferredFileName: nil) != nil)
        #expect(EpisodeFileMatcher.pick(files(["Show.S01E03-E04.mkv"]), for: ep(1, 5), preferredFileName: nil) == nil)
    }
    @Test func resolutionIsNotAnEpisode() {
        #expect(EpisodeFileMatcher.pick(files(["Show.S01.1080p/Show.S01E08.1080p.mkv"]), for: ep(1, 10), preferredFileName: nil) == nil)
    }
    @Test func seasonFolderForm() {
        #expect(EpisodeFileMatcher.pick(files(["Show Season 2/Episode 03.mkv"]), for: ep(2, 3), preferredFileName: nil) != nil)
        #expect(EpisodeFileMatcher.pick(files(["Show Season 2/Episode 03.mkv"]), for: ep(1, 3), preferredFileName: nil) == nil)
    }
    @Test func xForm() {
        #expect(EpisodeFileMatcher.pick(files(["show.2x05.hdtv.mkv"]), for: ep(2, 5), preferredFileName: nil) != nil)
        #expect(EpisodeFileMatcher.pick(files(["show.2x05.hdtv.mkv"]), for: ep(2, 50), preferredFileName: nil) == nil)
    }

    @Test func bareNumbersAfterTheEpisodeAreNotMoreEpisodes() {   // final review F2
        #expect(!EpisodeFileMatcher.matches("Show.S01E02.10bit.x265.mkv", season: 1, episode: 5))
        #expect(EpisodeFileMatcher.matches("Show.S01E02.10bit.x265.mkv", season: 1, episode: 2))
        #expect(!EpisodeFileMatcher.matches("Show.S01E01.2019.mkv", season: 1, episode: 5))
        #expect(!EpisodeFileMatcher.matches("Season 1/Show.S01E12.Love 2.mkv", season: 1, episode: 2))
        #expect(EpisodeFileMatcher.matches("Season 1/Show.S01E12.Love 2.mkv", season: 1, episode: 12))
        #expect(EpisodeFileMatcher.matches("Show.S01E01E02.mkv", season: 1, episode: 2))
        #expect(EpisodeFileMatcher.matches("Show.S01E01-E02.mkv", season: 1, episode: 2))
        #expect(EpisodeFileMatcher.matches("Show.S01E01-02.mkv", season: 1, episode: 2))
        #expect(EpisodeFileMatcher.matches("Season 2/Episode 03.mkv", season: 2, episode: 3))
    }
}
