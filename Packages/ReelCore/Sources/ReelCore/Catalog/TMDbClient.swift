import Foundation

public enum MediaKind: String, Sendable, Codable, Hashable { case movie, show }

public struct CatalogItem: Sendable, Hashable, Identifiable, Codable {
    public let id: Int
    public let kind: MediaKind
    public let title: String
    public let year: Int?
    public let posterPath: String?
    public let backdropPath: String?
    public let overview: String
    public init(id: Int, kind: MediaKind, title: String, year: Int?, posterPath: String?, backdropPath: String?, overview: String) {
        self.id = id; self.kind = kind; self.title = title; self.year = year
        self.posterPath = posterPath; self.backdropPath = backdropPath; self.overview = overview
    }
    /// Unique across movies and shows (TMDb ids overlap between the two).
    public var key: String { "\(kind.rawValue)-\(id)" }
}

public struct MovieDetails: Sendable, Equatable {
    public let item: CatalogItem
    public let imdbID: String?
    public let runtimeMinutes: Int?
    public let rating: Double
    public let genres: [String]
}
public struct SeasonSummary: Sendable, Equatable, Hashable {
    public let number: Int
    public let episodeCount: Int
    public let name: String
}
public struct ShowDetails: Sendable, Equatable {
    public let item: CatalogItem
    public let imdbID: String?
    public let seasons: [SeasonSummary]
    public let rating: Double
    public let genres: [String]
    public let episodeRuntimeMinutes: Int?
    /// Newest aired episode (TMDb last_episode_to_air); Play Next never goes past it.
    public var lastAired: EpisodeKey? = nil
}
public struct Episode: Sendable, Equatable, Identifiable, Hashable {
    public let id: Int
    public let season: Int
    public let number: Int
    public let title: String
    public let overview: String
    public let stillPath: String?
    public let runtimeMinutes: Int?
}
public enum ImageSize: String, Sendable { case poster = "w342", medium = "w780", backdrop = "w1280", original }

public enum CatalogError: Error, Equatable { case missingKey, unavailable }

public actor TMDbClient {
    static let base = "https://api.themoviedb.org/3"
    let http: HTTPClient
    let token: String
    let cache: ResponseCache
    let log: AppLog

    public init(http: HTTPClient, token: String, cache: ResponseCache, log: AppLog) {
        self.http = http; self.token = token; self.cache = cache; self.log = log
    }

    public static func imageURL(_ path: String, size: ImageSize) -> URL {
        URL(string: "https://image.tmdb.org/t/p/\(size.rawValue)\(path)")!
    }

    // MARK: raw JSON shapes
    struct Item: Decodable {
        let id: Int
        let media_type: String?
        let title: String?
        let name: String?
        let release_date: String?
        let first_air_date: String?
        let poster_path: String?
        let backdrop_path: String?
        let overview: String?
        var vote_count: Int? = nil
        var popularity: Double? = nil
        func catalog(defaultKind: MediaKind?) -> CatalogItem? {
            let kind: MediaKind? = switch media_type { case "movie": .movie; case "tv": .show; case nil: defaultKind; default: nil }
            guard let kind else { return nil }
            let date = release_date ?? first_air_date ?? ""
            return CatalogItem(id: id, kind: kind, title: title ?? name ?? "", year: Int(date.prefix(4)),
                               posterPath: poster_path, backdropPath: backdrop_path, overview: overview ?? "")
        }
    }
    struct Page: Decodable { let results: [Item] }
    struct Genre: Decodable { let name: String }
    struct Movie: Decodable { let imdb_id: String?; let runtime: Int?; let vote_average: Double?; let genres: [Genre]? }
    struct Show: Decodable {
        struct Season: Decodable { let season_number: Int; let episode_count: Int?; let name: String? }
        struct External: Decodable { let imdb_id: String? }
        let vote_average: Double?; let genres: [Genre]?; let seasons: [Season]?; let external_ids: External?; let episode_run_time: [Int]?
        struct Aired: Decodable { let season_number: Int; let episode_number: Int }
        var last_episode_to_air: Aired? = nil
    }
    struct SeasonBody: Decodable {
        struct E: Decodable { let id: Int; let season_number: Int; let episode_number: Int; let name: String?; let overview: String?; let still_path: String?; let runtime: Int? }
        let episodes: [E]
    }

    // MARK: API
    public func search(_ query: String) async throws -> [CatalogItem] {
        let page: Page = try await get("/search/multi", ["query": query, "include_adult": "false"], cached: false)
        // TMDb's own order often puts obscure exact matches first ("the office" → a 1996 short); rank by how well known it is.
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        func score(_ r: Item) -> Double {
            let name = (r.title ?? r.name ?? "").lowercased()
            return log10(Double(r.vote_count ?? 0) + 1) + 0.5 * log10((r.popularity ?? 0) + 1)
                + (name == q ? 1.5 : name.hasPrefix(q) ? 0.5 : 0) - (r.poster_path == nil ? 1 : 0)
        }
        let ranked = page.results.enumerated().sorted { a, b in
            let (sa, sb) = (score(a.element), score(b.element))
            return sa != sb ? sa > sb : a.offset < b.offset
        }
        return ranked.compactMap { $0.element.catalog(defaultKind: nil) }
    }

    /// Any list endpoint returning `results` (trending, popular, discover, recommendations…).
    public func list(_ path: String, _ params: [String: String] = [:], kind: MediaKind? = nil) async throws -> [CatalogItem] {
        let page: Page = try await get(path, params, cached: true)
        return page.results.compactMap { $0.catalog(defaultKind: kind) }
    }

    public func movie(_ id: Int) async throws -> MovieDetails {
        let item: Item = try await get("/movie/\(id)", [:], cached: true)
        let m: Movie = try await get("/movie/\(id)", [:], cached: true)
        return MovieDetails(item: item.catalog(defaultKind: .movie)!, imdbID: m.imdb_id, runtimeMinutes: m.runtime,
                            rating: m.vote_average ?? 0, genres: m.genres?.map(\.name) ?? [])
    }

    public func show(_ id: Int) async throws -> ShowDetails {
        let params = ["append_to_response": "external_ids"]
        let item: Item = try await get("/tv/\(id)", params, cached: true)
        let s: Show = try await get("/tv/\(id)", params, cached: true)
        let seasons = (s.seasons ?? []).map { SeasonSummary(number: $0.season_number, episodeCount: $0.episode_count ?? 0, name: $0.name ?? "Season \($0.season_number)") }
        let ordered = seasons.filter { $0.number > 0 }.sorted { $0.number < $1.number } + seasons.filter { $0.number == 0 }
        return ShowDetails(item: item.catalog(defaultKind: .show)!, imdbID: s.external_ids?.imdb_id, seasons: ordered,
                           rating: s.vote_average ?? 0, genres: s.genres?.map(\.name) ?? [], episodeRuntimeMinutes: s.episode_run_time?.first,
                           lastAired: s.last_episode_to_air.map { EpisodeKey(season: $0.season_number, episode: $0.episode_number) })
    }

    public func season(show id: Int, number: Int) async throws -> [Episode] {
        let body: SeasonBody = try await get("/tv/\(id)/season/\(number)", [:], cached: true)
        return body.episodes.map { Episode(id: $0.id, season: $0.season_number, number: $0.episode_number, title: $0.name ?? "Episode \($0.episode_number)",
                                           overview: $0.overview ?? "", stillPath: $0.still_path, runtimeMinutes: $0.runtime) }
    }

    private func get<T: Decodable>(_ path: String, _ params: [String: String], cached: Bool) async throws -> T {
        guard !token.isEmpty else { throw CatalogError.missingKey }
        var comps = URLComponents(string: Self.base + path)!
        comps.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        let url = comps.url!
        if cached, let data = cache.data(for: url.absoluteString), let value = try? JSONDecoder().decode(T.self, from: data) {
            return value
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let r = try await http.send(req)
        guard r.isSuccess else {
            log.error("tmdb \(path) HTTP \(r.status)")
            throw CatalogError.unavailable
        }
        let value = try JSONDecoder().decode(T.self, from: r.body)
        if cached { cache.store(r.body, for: url.absoluteString) }
        return value
    }
}
