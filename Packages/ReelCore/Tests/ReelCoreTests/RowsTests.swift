import Foundation
import Testing
@testable import ReelCore

struct RowsTests {
    func e(_ show: Int, _ s: Int, _ ep: Int, _ p: Double?, _ t: TimeInterval) -> ContinueEntry {
        ContinueEntry(showOrMovieTmdb: show, kind: .show, media: .episode(showTmdb: show, showImdb: "tt\(show)", season: s, episode: ep), progress: p, pausedAt: fixedNow + t)
    }
    func item(_ id: Int, _ kind: MediaKind) -> CatalogItem { CatalogItem(id: id, kind: kind, title: "\(id)", year: nil, posterPath: nil, backdropPath: nil, overview: "") }

    @Test func homeOrderMatchesKodi() {
        #expect(Rows.home.map(\.title) == ["Continue Watching TV", "Continue Watching Movies", "Recommended", "Trending Movies", "Trending Shows",
                                           "Popular Movies", "Popular Shows", "In Cinemas", "Airing Today", "My List"])
        #expect(!Rows.home.contains { $0.title.contains("Next Up") || $0.title.contains("Recently Watched") })
        #expect(Rows.movies.count == 13 && Rows.tv.count == 14)
    }

    @Test func continueTVOnePerShowPartwayFirst() {
        let merged = ContinueWatching.mergeTV(partway: [e(1, 2, 5, 40, 10), e(2, 1, 3, 20, 50)],
                                              next: [e(1, 2, 6, nil, 100), e(3, 4, 1, nil, 5)])
        #expect(merged.map(\.showOrMovieTmdb) == [2, 1, 3])
        #expect(merged[1].media == .episode(showTmdb: 1, showImdb: "tt1", season: 2, episode: 5))
    }

    @Test func recommendedAlternatesAndExcludes() {
        let r = ContinueWatching.interleave([item(1, .movie), item(2, .movie), item(3, .movie)], [item(1, .show), item(9, .show)],
                                            excluding: ["movie-2"], cap: 40)
        #expect(r.map(\.key) == ["movie-1", "show-1", "show-9", "movie-3"])
        #expect(ContinueWatching.interleave((1...50).map { item($0, .movie) }, [], excluding: []).count == 40)
    }
}

struct RoundRobinTests {
    func item(_ id: Int) -> CatalogItem { CatalogItem(id: id, kind: .movie, title: "\(id)", year: nil, posterPath: nil, backdropPath: nil, overview: "") }
    @Test func takesOneFromEachListInTurn() {
        let out = ContinueWatching.roundRobin([[item(1), item(2), item(3)], [item(4)], [item(5), item(1)]])
        #expect(out.map(\.id) == [1, 4, 5, 2, 3])
    }
}
