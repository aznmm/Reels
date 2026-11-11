import Foundation

/// One row on Home / Movies / TV Shows (Kodi carry-over L2, L6, L7, L9).
public struct RowSpec: Sendable, Hashable, Identifiable {
    public enum Source: Sendable, Hashable {
        case tmdb(path: String, params: [String: String], kind: MediaKind?)
        case continueTV, continueMovies, myList
        case recommended(MediaKind?)
    }
    public let id: String
    public let title: String
    public let source: Source
    public init(_ id: String, _ title: String, _ source: Source) { self.id = id; self.title = title; self.source = source }

    static func tmdb(_ id: String, _ title: String, _ path: String, _ kind: MediaKind?, _ params: [String: String] = [:]) -> RowSpec {
        RowSpec(id, title, .tmdb(path: path, params: params, kind: kind))
    }
    static func genre(_ kind: MediaKind, _ title: String, _ genre: Int) -> RowSpec {
        tmdb("\(kind.rawValue)-genre-\(genre)", title, kind == .movie ? "/discover/movie" : "/discover/tv", kind,
             ["with_genres": "\(genre)", "sort_by": "popularity.desc", "vote_count.gte": "100"])
    }
}

public enum Rows {
    /// L2: My List last; never Next Up or Recently Watched (L3).
    public static let home: [RowSpec] = [
        RowSpec("continue-tv", "Continue Watching TV", .continueTV),
        RowSpec("continue-movies", "Continue Watching Movies", .continueMovies),
        RowSpec("recommended", "Recommended", .recommended(nil)),
        .tmdb("trending-movies", "Trending Movies", "/trending/movie/day", .movie),
        .tmdb("trending-shows", "Trending Shows", "/trending/tv/day", .show),
        .tmdb("popular-movies", "Popular Movies", "/movie/popular", .movie),
        .tmdb("popular-shows", "Popular Shows", "/tv/popular", .show),
        .tmdb("in-cinemas", "In Cinemas", "/movie/now_playing", .movie),
        .tmdb("airing-today", "Airing Today", "/tv/airing_today", .show),
        RowSpec("my-list", "My List", .myList),
    ]
    /// L6
    public static let movies: [RowSpec] = [
        .tmdb("m-trending-week", "Trending This Week", "/trending/movie/week", .movie),
        .tmdb("m-popular", "Popular", "/movie/popular", .movie),
        RowSpec("m-recommended", "Recommended Movies", .recommended(.movie)),
        .tmdb("m-in-cinemas", "In Cinemas", "/movie/now_playing", .movie),
        .tmdb("m-top-rated", "Top Rated", "/movie/top_rated", .movie),
        .genre(.movie, "Action", 28), .genre(.movie, "Comedy", 35), .genre(.movie, "Horror", 27),
        .genre(.movie, "Sci-Fi", 878), .genre(.movie, "Drama", 18), .genre(.movie, "Thriller", 53),
        .genre(.movie, "Romance", 10749), .genre(.movie, "Animation", 16),
    ]
    /// L7
    public static let tv: [RowSpec] = [
        .tmdb("t-trending-week", "Trending This Week", "/trending/tv/week", .show),
        .tmdb("t-popular", "Popular", "/tv/popular", .show),
        RowSpec("t-recommended", "Recommended Shows", .recommended(.show)),
        .tmdb("t-airing-today", "Airing Today", "/tv/airing_today", .show),
        .tmdb("t-on-this-week", "On This Week", "/tv/on_the_air", .show),
        .tmdb("t-top-rated", "Top Rated", "/tv/top_rated", .show),
        .genre(.show, "Action & Adventure", 10759), .genre(.show, "Comedy", 35), .genre(.show, "Crime", 80),
        .genre(.show, "Animation", 16), .genre(.show, "Drama", 18), .genre(.show, "Sci-Fi & Fantasy", 10765),
        .genre(.show, "Mystery", 9648), .genre(.show, "Reality", 10764),
    ]
    /// L8 banners.
    public static let homeBanner = RowSpec.tmdb("banner-home", "Trending Today", "/trending/all/day", nil)
    public static let moviesBanner = RowSpec.tmdb("banner-movies", "Popular Movies", "/movie/popular", .movie)
    public static let tvBanner = RowSpec.tmdb("banner-tv", "Trending Shows", "/trending/tv/day", .show)
}

/// A card in a Continue Watching row: what to play and where to resume.
public struct ContinueEntry: Sendable, Equatable, Identifiable {
    public let showOrMovieTmdb: Int
    public let kind: MediaKind
    public let media: MediaRef
    public let progress: Double?       // nil = next episode, not started
    public let pausedAt: Date
    /// A new season or new episodes of a show you'd caught up on (pausedAt is then the air date).
    public var isNew = false
    public var id: String { media.key }
    public init(showOrMovieTmdb: Int, kind: MediaKind, media: MediaRef, progress: Double?, pausedAt: Date, isNew: Bool = false) {
        self.showOrMovieTmdb = showOrMovieTmdb; self.kind = kind; self.media = media; self.progress = progress; self.pausedAt = pausedAt
        self.isNew = isNew
    }
}

/// A show in your Trakt history: how many episodes have aired and how many you've seen (specials left out).
public struct WatchedShow: Sendable, Equatable {
    public let tmdb: Int
    public let imdb: String
    public let lastWatched: Date
    public let airedEpisodes: Int
    public let watchedEpisodes: Int
    public init(tmdb: Int, imdb: String, lastWatched: Date, airedEpisodes: Int, watchedEpisodes: Int) {
        self.tmdb = tmdb; self.imdb = imdb; self.lastWatched = lastWatched; self.airedEpisodes = airedEpisodes; self.watchedEpisodes = watchedEpisodes
    }
}

public enum ContinueWatching {
    /// L4: one card per show, the show you watched most recently first (partway or next episode, whichever is newer).
    public static func mergeTV(partway: [ContinueEntry], next: [ContinueEntry]) -> [ContinueEntry] {
        // Most recent first across both lists: the show you just watched leads, whether you stopped partway or finished
        // the episode. One card per show, from its latest activity (partway wins a tie).
        var seen = Set<Int>()
        let all = (partway + next).enumerated().sorted { $0.element.pausedAt != $1.element.pausedAt ? $0.element.pausedAt > $1.element.pausedAt : $0.offset < $1.offset }
        return all.map(\.element).filter { seen.insert($0.showOrMovieTmdb).inserted }
    }

    /// L4b: shows worth checking for a new season: more episodes aired than you've seen, not hidden from progress
    /// on Trakt, not already in the row. Most recently watched first, capped so a big history stays quick.
    public static func newEpisodeCandidates(_ shows: [WatchedShow], hidden: Set<Int>, skipping: Set<Int>, cap: Int = 60) -> [WatchedShow] {
        Array(shows.filter { $0.airedEpisodes > $0.watchedEpisodes && !hidden.contains($0.tmdb) && !skipping.contains($0.tmdb) }
            .sorted { $0.lastWatched > $1.lastWatched }.prefix(cap))
    }

    /// How long a new season stays "new" in Continue Watching if you don't start it.
    public static let newEpisodeWindow: TimeInterval = 120 * 86400

    /// The next episode is new when it aired after you last watched the show (else you'd stopped watching it),
    /// has aired, and aired within the window.
    public static func isNew(airDate: Date?, lastWatched: Date, now: Date = Date()) -> Bool {
        guard let airDate else { return false }
        return airDate > lastWatched && airDate <= now && now.timeIntervalSince(airDate) <= newEpisodeWindow
    }

    /// Take one from each list in turn, skipping duplicates.
    public static func roundRobin(_ lists: [[CatalogItem]]) -> [CatalogItem] {
        var out: [CatalogItem] = [], seen = Set<String>()
        let longest = lists.map(\.count).max() ?? 0
        for i in 0..<longest { for l in lists where i < l.count && seen.insert(l[i].key).inserted { out.append(l[i]) } }
        return out
    }

    /// L5: alternate movies and shows, drop excluded keys and duplicates, cap.
    public static func interleave(_ movies: [CatalogItem], _ shows: [CatalogItem], excluding: Set<String>, cap: Int = 40) -> [CatalogItem] {
        var out: [CatalogItem] = []
        var seen = excluding
        var m = movies.makeIterator(), s = shows.makeIterator()
        var mDone = false, sDone = false
        while out.count < cap && !(mDone && sDone) {
            if !mDone { if let x = m.next() { if seen.insert(x.key).inserted { out.append(x) } } else { mDone = true } }
            if out.count >= cap { break }
            if !sDone { if let x = s.next() { if seen.insert(x.key).inserted { out.append(x) } } else { sDone = true } }
        }
        return out
    }
}
