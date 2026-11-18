import Foundation

public enum ScrobbleAction: String, Sendable, Codable { case start, pause, stop }
public struct EpisodeKey: Sendable, Hashable, Codable {
    public let season: Int
    public let episode: Int
    public init(season: Int, episode: Int) { self.season = season; self.episode = episode }
}
public struct ShowWatchedProgress: Sendable, Equatable {
    public let completed: Set<EpisodeKey>
    public let next: EpisodeKey?
}
public enum TraktError: Error, Equatable { case http(Int) }

extension ShowWatchedProgress {
    /// How many episodes before this one you haven't watched. `episodeCounts` maps season number to its episode
    /// count; specials only count before a special.
    public func unwatchedBefore(season: Int, episode: Int, episodeCounts: [Int: Int]) -> Int {
        var keys = (1..<max(episode, 1)).map { EpisodeKey(season: season, episode: $0) }
        if season > 1 {
            for s in 1..<season { keys += (0..<(episodeCounts[s] ?? 0)).map { EpisodeKey(season: s, episode: $0 + 1) } }
        }
        return keys.count { !completed.contains($0) }
    }
}

public protocol TraktScrobbling: Sendable {
    func scrobble(_ action: ScrobbleAction, media: MediaRef, progress: Double) async throws
}

public actor TraktClient: TraktScrobbling {
    let http: HTTPClient
    let auth: TraktAuth
    let clientID: String
    let log: AppLog
    let now: @Sendable () -> Date
    private var playbackCache: [String: (at: Date, items: [[String: Any]])] = [:]

    public init(http: HTTPClient, auth: TraktAuth, clientID: String, log: AppLog, now: @escaping @Sendable () -> Date = { Date() }) {
        self.http = http; self.auth = auth; self.clientID = clientID; self.log = log; self.now = now
    }

    // MARK: requests
    func send(_ method: String, _ path: String, body: Any? = nil) async throws -> HTTPResponse {
        func build(_ token: String) throws -> URLRequest {
            var r = URLRequest(url: URL(string: TraktAuth.base + path)!)
            r.httpMethod = method
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue("2", forHTTPHeaderField: "trakt-api-version")
            r.setValue(clientID, forHTTPHeaderField: "trakt-api-key")
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
            return r
        }
        var r = try await http.send(try build(try await auth.accessToken()))
        if r.status == 401 { r = try await http.send(try build(try await auth.refreshAfterUnauthorized())) }
        if r.status == 401 { await auth.signOut(); throw AuthError.signedOut }
        return r
    }

    func getArray(_ path: String) async throws -> [[String: Any]] {
        let r = try await send("GET", path)
        guard r.isSuccess else { log.error("trakt GET \(path) HTTP \(r.status)"); throw TraktError.http(r.status) }
        return ((try? JSONSerialization.jsonObject(with: r.body)) as? [[String: Any]]) ?? []
    }

    // MARK: API
    /// R5: a Trakt link is checked by asking Trakt who we are.
    public func username() async throws -> String {
        let r = try await send("GET", "/users/settings")
        guard r.isSuccess, let user = jsonObject(r.body)?["user"] as? [String: Any], let name = user["username"] as? String else {
            throw TraktError.http(r.status)
        }
        return name
    }

    public func progress(for media: MediaRef) async throws -> Double? {
        let kind = if case .movie = media { "movies" } else { "episodes" }
        let items = try await playback(kind)
        for item in items {
            switch media {
            case let .movie(tmdb, _):
                if ids(item["movie"])?["tmdb"] as? Int == tmdb { return item["progress"] as? Double }
            case let .episode(show, _, s, e):
                let ep = item["episode"] as? [String: Any]
                if ids(item["show"])?["tmdb"] as? Int == show, ep?["season"] as? Int == s, ep?["number"] as? Int == e {
                    return item["progress"] as? Double
                }
            }
        }
        return nil
    }

    /// Raw playback list (for Continue Watching in stage 3), cached 60 s.
    public func playback(_ kind: String) async throws -> [[String: Any]] {
        if let c = playbackCache[kind], now().timeIntervalSince(c.at) < 60 { return c.items }
        let items = try await getArray("/sync/playback/\(kind)")
        playbackCache[kind] = (now(), items)
        return items
    }

    public func invalidatePlayback() { playbackCache = [:] }

    public func showProgress(imdbID: String) async throws -> ShowWatchedProgress {
        let r = try await send("GET", "/shows/\(imdbID)/progress/watched?hidden=false&specials=false")
        guard r.isSuccess, let j = jsonObject(r.body) else { throw TraktError.http(r.status) }
        var done = Set<EpisodeKey>()
        for season in j["seasons"] as? [[String: Any]] ?? [] {
            guard let s = season["number"] as? Int else { continue }
            for e in season["episodes"] as? [[String: Any]] ?? [] where e["completed"] as? Bool == true {
                if let n = e["number"] as? Int { done.insert(EpisodeKey(season: s, episode: n)) }
            }
        }
        let next = (j["next_episode"] as? [String: Any]).flatMap { n -> EpisodeKey? in
            guard let s = n["season"] as? Int, let e = n["number"] as? Int else { return nil }
            return EpisodeKey(season: s, episode: e)
        }
        return ShowWatchedProgress(completed: done, next: next)
    }

    public func markWatched(_ media: MediaRef) async throws {
        let r = try await send("POST", "/sync/history", body: historyBody(media))
        guard r.isSuccess else { throw TraktError.http(r.status) }
        // Adding to history leaves the paused spot behind, which would keep the title in Continue Watching.
        invalidatePlayback()
        let kind = if case .movie = media { "movies" } else { "episodes" }
        for item in (try? await playback(kind)) ?? [] where matches(item, media) {
            if let id = item["id"] as? Int { _ = try? await send("DELETE", "/sync/playback/\(id)") }
        }
        invalidatePlayback()
    }

    /// Marks an episode and every one before it watched: earlier seasons whole, this season up to the episode.
    public func markWatched(show: Int, throughSeason season: Int, episode: Int) async throws {
        let r = try await send("POST", "/sync/history", body: Self.historyThroughBody(show: show, season: season, episode: episode))
        guard r.isSuccess else { throw TraktError.http(r.status) }
        // Saved spots for those episodes would keep the show in Continue Watching on an old episode.
        invalidatePlayback()
        for item in (try? await playback("episodes")) ?? [] where Self.isAtOrBefore(item, show: show, season: season, episode: episode) {
            if let id = item["id"] as? Int { _ = try? await send("DELETE", "/sync/playback/\(id)") }
        }
        invalidatePlayback()
    }

    /// Trakt fills in a season sent without episodes with all of its aired episodes. Specials (season 0) only
    /// cover earlier specials.
    static func historyThroughBody(show: Int, season: Int, episode: Int) -> [String: Any] {
        let earlier: [[String: Any]] = season > 1 ? (1..<season).map { ["number": $0] } : []
        let this: [String: Any] = ["number": season, "episodes": (1...max(episode, 1)).map { ["number": $0] }]
        return ["shows": [["ids": ["tmdb": show], "seasons": earlier + [this]]]]
    }

    static func isAtOrBefore(_ item: [String: Any], show: Int, season: Int, episode: Int) -> Bool {
        guard ((item["show"] as? [String: Any])?["ids"] as? [String: Any])?["tmdb"] as? Int == show,
              let ep = item["episode"] as? [String: Any], let s = ep["season"] as? Int, let e = ep["number"] as? Int else { return false }
        if season == 0 { return s == 0 && e <= episode }
        return s >= 1 && (s < season || (s == season && e <= episode))
    }

    public func markUnwatched(_ media: MediaRef) async throws {
        let r = try await send("POST", "/sync/history/remove", body: historyBody(media))
        guard r.isSuccess else { throw TraktError.http(r.status) }
    }

    func matches(_ item: [String: Any], _ media: MediaRef) -> Bool {
        switch media {
        case let .movie(tmdb, _): return ids(item["movie"])?["tmdb"] as? Int == tmdb
        case let .episode(show, _, s, e):
            let ep = item["episode"] as? [String: Any]
            return ids(item["show"])?["tmdb"] as? Int == show && ep?["season"] as? Int == s && ep?["number"] as? Int == e
        }
    }

    public func isOnWatchlist(_ kind: MediaKind, tmdb: Int) async throws -> Bool {
        try await watchlistIDs(kind).contains(tmdb)
    }

    /// TMDb ids on the watchlist ("My List"), newest first as Trakt returns them.
    public func watchlistIDs(_ kind: MediaKind) async throws -> [Int] {
        let key = kind == .movie ? "movie" : "show"
        return try await getArray("/sync/watchlist/\(kind == .movie ? "movies" : "shows")").compactMap { ids($0[key])?["tmdb"] as? Int }
    }

    public func setWatchlist(_ kind: MediaKind, tmdb: Int, on: Bool) async throws {
        let body = [kind == .movie ? "movies" : "shows": [["ids": ["tmdb": tmdb]]]]
        let r = try await send("POST", on ? "/sync/watchlist" : "/sync/watchlist/remove", body: body)
        guard r.isSuccess else { throw TraktError.http(r.status) }
    }

    public func scrobble(_ action: ScrobbleAction, media: MediaRef, progress: Double) async throws {
        var body = mediaBody(media)
        body["progress"] = (progress * 100).rounded() / 100
        // Trakt removed /scrobble/pause (Dec 2025; it answers 422). A stop under 80% saves the spot the same way.
        let r = try await send("POST", "/scrobble/\(action == .start ? "start" : "stop")", body: body)
        if r.status == 422 && action != .start {   // stop has a minimum progress: a few seconds in, there's no spot to save
            log.info("trakt \(action.rawValue) \(media.logName) \(String(format: "%.1f", progress))%: too little watched to save (HTTP 422)")
            return
        }
        guard r.isSuccess || r.status == 409 else { throw TraktError.http(r.status) }
        log.info("trakt scrobble \(action.rawValue) \(media.logName) \(String(format: "%.1f", progress))% → HTTP \(r.status)")
        if action != .start { invalidatePlayback() }
    }

    static func date(_ s: Any?) -> Date {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (s as? String).flatMap { f.date(from: $0) } ?? .distantPast
    }

    /// Shows watched recently, newest first, for Continue Watching TV's next episodes (L4).
    public func recentlyWatchedShows(limit: Int = 10) async throws -> [(tmdb: Int, imdb: String, at: Date)] {
        let rows = try await getArray("/sync/watched/shows?extended=noseasons").compactMap { row -> (tmdb: Int, imdb: String, at: Date)? in
            guard let ids = ids(row["show"]), let tmdb = ids["tmdb"] as? Int, let imdb = ids["imdb"] as? String else { return nil }
            return (tmdb, imdb, Self.date(row["last_watched_at"]))
        }
        return Array(rows.sorted { $0.at > $1.at }.prefix(limit))
    }

    /// L4b: every watched show with aired and seen episode counts (one call, for spotting new seasons).
    public func watchedShows() async throws -> [WatchedShow] {
        try await getArray("/sync/watched/shows?extended=full").compactMap { row -> WatchedShow? in
            guard let show = row["show"] as? [String: Any], let ids = ids(show), let tmdb = ids["tmdb"] as? Int,
                  let imdb = ids["imdb"] as? String else { return nil }
            let seen = (row["seasons"] as? [[String: Any]] ?? []).filter { ($0["number"] as? Int ?? 0) > 0 }
                .reduce(0) { $0 + (($1["episodes"] as? [Any])?.count ?? 0) }
            return WatchedShow(tmdb: tmdb, imdb: imdb, lastWatched: Self.date(row["last_watched_at"]),
                               airedEpisodes: show["aired_episodes"] as? Int ?? 0, watchedEpisodes: seen)
        }
    }

    /// Shows hidden from progress on Trakt: they never come back to Continue Watching (TMDb ids).
    public func hiddenShows() async throws -> Set<Int> {
        Set(try await getArray("/users/hidden/progress_watched?type=show&limit=1000").compactMap { ids($0["show"])?["tmdb"] as? Int })
    }

    /// Continue Watching Movies: movies paused partway (1% or more), newest first.
    public func continueMovies() async throws -> [ContinueEntry] {
        try await playback("movies").compactMap { row -> ContinueEntry? in
            guard let p = row["progress"] as? Double, p >= 1, let ids = ids(row["movie"]),
                  let tmdb = ids["tmdb"] as? Int, let imdb = ids["imdb"] as? String else { return nil }
            return ContinueEntry(showOrMovieTmdb: tmdb, kind: .movie, media: .movie(tmdb: tmdb, imdb: imdb), progress: p, pausedAt: Self.date(row["paused_at"]))
        }.latestPerTitle()
    }

    /// Episodes paused partway (1% or more).
    public func partwayEpisodes() async throws -> [ContinueEntry] {
        try await playback("episodes").compactMap { row -> ContinueEntry? in
            guard let p = row["progress"] as? Double, p >= 1, let ids = ids(row["show"]),
                  let tmdb = ids["tmdb"] as? Int, let imdb = ids["imdb"] as? String,
                  let ep = row["episode"] as? [String: Any], let s = ep["season"] as? Int, let e = ep["number"] as? Int else { return nil }
            return ContinueEntry(showOrMovieTmdb: tmdb, kind: .show, media: .episode(showTmdb: tmdb, showImdb: imdb, season: s, episode: e), progress: p, pausedAt: Self.date(row["paused_at"]))
        }.latestPerTitle()
    }

    /// The next unwatched episode of each recently watched show, newest first.
    public func nextEpisodes(limit: Int = 10) async throws -> [ContinueEntry] {
        let shows = try await recentlyWatchedShows(limit: limit)
        var out: [ContinueEntry] = []
        for show in shows {
            guard let next = try? await showProgress(imdbID: show.imdb).next else { continue }
            out.append(ContinueEntry(showOrMovieTmdb: show.tmdb, kind: .show,
                                     media: .episode(showTmdb: show.tmdb, showImdb: show.imdb, season: next.season, episode: next.episode),
                                     progress: nil, pausedAt: show.at))
        }
        return out
    }

    /// Every watched movie or show (TMDb ids), to keep them out of Recommended.
    public func watchedIDs(_ kind: MediaKind) async throws -> [Int] {
        let key = kind == .movie ? "movie" : "show"
        return try await getArray("/sync/watched/\(kind == .movie ? "movies" : "shows?extended=noseasons")").compactMap { ids($0[key])?["tmdb"] as? Int }
    }

    /// Trakt's personal recommendations (L5), as TMDb ids.
    public func recommendations(_ kind: MediaKind, limit: Int = 20) async throws -> [Int] {
        let key = kind == .movie ? "movie" : "show"
        let rows = try await getArray("/recommendations/\(kind == .movie ? "movies" : "shows")?limit=\(limit)&ignore_collected=true&ignore_watchlisted=true")
        return rows.compactMap { (ids($0[key]) ?? ids($0))?["tmdb"] as? Int }
    }

    /// Movie or show TMDb ids from the user's history (seeds for "more like this").
    public func historyIDs(_ kind: MediaKind, limit: Int = 10) async throws -> [Int] {
        let key = kind == .movie ? "movie" : "show"
        return try await getArray("/sync/history/\(kind == .movie ? "movies" : "shows")?limit=\(limit)").compactMap { ids($0[key])?["tmdb"] as? Int }
    }

    // MARK: helpers
    func ids(_ any: Any?) -> [String: Any]? { (any as? [String: Any])?["ids"] as? [String: Any] }

    func mediaBody(_ media: MediaRef) -> [String: Any] {
        switch media {
        case let .movie(tmdb, _): ["movie": ["ids": ["tmdb": tmdb]]]
        case let .episode(show, _, s, e): ["show": ["ids": ["tmdb": show]], "episode": ["season": s, "number": e]]
        }
    }

    func historyBody(_ media: MediaRef) -> [String: Any] {
        switch media {
        case let .movie(tmdb, _): ["movies": [["ids": ["tmdb": tmdb]]]]
        case let .episode(show, _, s, e): ["shows": [["ids": ["tmdb": show], "seasons": [["number": s, "episodes": [["number": e]]]]]]]
        }
    }
}


extension Array where Element == ContinueEntry {
    /// Newest first, one entry per movie or episode: Kodi and Reel can each have a saved spot for the same title,
    /// and two cards with one id leave a blank gap in the row.
    func latestPerTitle() -> [ContinueEntry] {
        var seen = Set<String>()
        return sorted { $0.pausedAt > $1.pausedAt }.filter { seen.insert($0.id).inserted }
    }
}
