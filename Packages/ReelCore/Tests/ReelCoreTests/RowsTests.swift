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

    /// The show you watched last comes first, whether you stopped partway or finished an episode (High Potential, 2026-11-10).
    @Test func continueTVMostRecentFirstOnePerShow() {
        let merged = ContinueWatching.mergeTV(partway: [e(1, 2, 5, 40, 10), e(2, 1, 3, 20, 50)],
                                              next: [e(1, 2, 6, nil, 100), e(3, 4, 1, nil, 5)])
        #expect(merged.map(\.showOrMovieTmdb) == [1, 2, 3])
        #expect(merged[0].media == .episode(showTmdb: 1, showImdb: "tt1", season: 2, episode: 6))
        // Stopped partway after the last finished episode: the partway one stays.
        let partway = ContinueWatching.mergeTV(partway: [e(1, 2, 7, 30, 200)], next: [e(1, 2, 6, nil, 100)])
        #expect(partway.map(\.media) == [.episode(showTmdb: 1, showImdb: "tt1", season: 2, episode: 7)])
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

/// L4b: a new season (or new episodes) of a show you'd caught up on joins Continue Watching TV once it airs.
struct NewEpisodesTests {
    let day: TimeInterval = 86400
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func show(_ tmdb: Int, aired: Int, seen: Int, daysAgo: Double = 30) -> WatchedShow {
        WatchedShow(tmdb: tmdb, imdb: "tt\(tmdb)", lastWatched: now - daysAgo * day, airedEpisodes: aired, watchedEpisodes: seen)
    }

    @Test func onlyShowsWithUnseenEpisodesAreChecked() {
        let shows = [show(1, aired: 20, seen: 20), show(2, aired: 30, seen: 20), show(3, aired: 12, seen: 10), show(4, aired: 9, seen: 8), show(5, aired: 9, seen: 1)]
        let picked = ContinueWatching.newEpisodeCandidates(shows, hidden: [3], skipping: [4])
        #expect(picked.map(\.tmdb) == [2, 5])   // 1 is caught up, 3 hidden on Trakt, 4 already in the row
    }

    @Test func newMeansAiredSinceYouLastWatchedAndRecently() {
        let lastWatched = now - 200 * day
        #expect(ContinueWatching.isNew(airDate: now - 3 * day, lastWatched: lastWatched, now: now))        // new season premiered this week
        #expect(!ContinueWatching.isNew(airDate: now - 250 * day, lastWatched: lastWatched, now: now))     // aired before you stopped: you dropped it
        #expect(!ContinueWatching.isNew(airDate: now - 150 * day, lastWatched: now - 400 * day, now: now)) // came out months ago, not new any more
        #expect(!ContinueWatching.isNew(airDate: now + 2 * day, lastWatched: lastWatched, now: now))      // not aired yet
        #expect(!ContinueWatching.isNew(airDate: nil, lastWatched: lastWatched, now: now))
    }
}
