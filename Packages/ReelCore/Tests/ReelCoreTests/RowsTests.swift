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
        #expect(Rows.movies.count == 18 && Rows.tv.count == 19)
    }

    @Test func streamingRowsAfterTheMainRows() {
        let names = ["Apple TV", "Netflix", "Paramount+", "HBO Max", "Prime Video"]
        #expect(Array(Rows.movies.map(\.title)[4..<9]) == names)
        #expect(Array(Rows.tv.map(\.title)[5..<10]) == names)
        #expect(Rows.tv[7].source == .streaming(providers: "2303|2616", kind: .show) && Rows.tv[7].icon != nil)
    }

    @Test func streamingQueries() {
        let now = Date(timeIntervalSince1970: 1_795_000_000)   // 2026-11-18
        let m = Streaming.queries(.movie, providers: "8", now: now)
        #expect(m.popular["with_watch_providers"] == "8" && m.popular["watch_region"] == "US" && m.popular["primary_release_date.gte"] == nil)
        #expect(m.new["primary_release_date.gte"] == "2026-05-22")
        let t = Streaming.queries(.show, providers: "9", now: now)
        #expect(t.new["air_date.gte"] == "2026-09-19" && t.new["without_genres"] == "10763|10767")
    }

    @Test func streamingMixAlternatesWithoutRepeats() {
        let mixed = Streaming.mix(popular: [item(1, .movie), item(2, .movie), item(3, .movie)], new: [item(9, .movie), item(2, .movie)])
        #expect(mixed.map(\.id) == [1, 9, 2, 3])
    }

    @Test func unwatchedBeforeCountsEarlierSeasonsAndEpisodes() {
        let p = ShowWatchedProgress(completed: [EpisodeKey(season: 1, episode: 1), EpisodeKey(season: 2, episode: 1)], next: nil)
        #expect(p.unwatchedBefore(season: 2, episode: 3, episodeCounts: [1: 3, 2: 8]) == 3)   // S1E2, S1E3, S2E2
        #expect(p.unwatchedBefore(season: 1, episode: 1, episodeCounts: [1: 3]) == 0)
    }

    @Test func markThroughBodyCoversEarlierSeasons() throws {
        let body = TraktClient.historyThroughBody(show: 42, season: 3, episode: 2)
        let shows = try #require(body["shows"] as? [[String: Any]])
        let seasons = try #require(shows.first?["seasons"] as? [[String: Any]])
        #expect(seasons.map { $0["number"] as? Int } == [1, 2, 3])
        #expect(seasons[0]["episodes"] == nil)
        #expect((seasons[2]["episodes"] as? [[String: Int]])?.map { $0["number"] } == [1, 2])
        let item: [String: Any] = ["show": ["ids": ["tmdb": 42]], "episode": ["season": 3, "number": 2]]
        #expect(TraktClient.isAtOrBefore(item, show: 42, season: 3, episode: 2))
        #expect(!TraktClient.isAtOrBefore(item, show: 42, season: 3, episode: 1))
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
