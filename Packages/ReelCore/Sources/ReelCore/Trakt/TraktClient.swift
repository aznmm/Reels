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
        invalidatePlayback()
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
        let r = try await send("POST", "/scrobble/\(action.rawValue)", body: body)
        guard r.isSuccess || r.status == 409 else { throw TraktError.http(r.status) }
        log.info("trakt scrobble \(action.rawValue) \(media.logName) \(String(format: "%.1f", progress))% → HTTP \(r.status)")
        if action != .start { invalidatePlayback() }
    }

    /// Shows watched recently: (tmdb, imdb, lastWatched), newest first, for Continue Watching TV's next episodes (L4).
    public func recentlyWatchedShows(limit: Int = 10) async throws -> [(tmdb: Int, imdb: String, at: Date)] {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let rows = try await getArray("/sync/watched/shows?extended=noseasons").compactMap { row -> (Int, String, Date)? in
            guard let ids = ids(row["show"]), let tmdb = ids["tmdb"] as? Int, let imdb = ids["imdb"] as? String else { return nil }
            let at = (row["last_watched_at"] as? String).flatMap { f.date(from: $0) } ?? .distantPast
            return (tmdb, imdb, at)
        }
        return Array(rows.sorted { $0.2 > $1.2 }.prefix(limit)).map { (tmdb: $0.0, imdb: $0.1, at: $0.2) }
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

