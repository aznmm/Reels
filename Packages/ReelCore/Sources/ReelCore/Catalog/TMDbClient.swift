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

public struct Person: Sendable, Hashable, Identifiable {
    public let id: Int
    public let name: String
    public let role: String
    public let profilePath: String?
    public init(id: Int, name: String, role: String, profilePath: String?) { self.id = id; self.name = name; self.role = role; self.profilePath = profilePath }
}
public struct InfoLine: Sendable, Hashable {
    public let label: String
    public let value: String
    public init(label: String, value: String) { self.label = label; self.value = value }
}

/// The title page's extras, Apple TV style: logo, rating badge, cast & crew, more like this, information.
public struct TitleExtras: Sendable, Equatable {
    public var logoPath: String?
    public var certification: String?
    public var cast: [Person] = []
    public var crew: [Person] = []
    public var related: [CatalogItem] = []
    public var info: [InfoLine] = []
    public init() {}
}

public struct MovieDetails: Sendable, Equatable {
    public let item: CatalogItem
    public let imdbID: String?
    public let runtimeMinutes: Int?
    public let rating: Double
    public let genres: [String]
    public var extras = TitleExtras()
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
    public var extras = TitleExtras()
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
    public var airDate: Date? = nil
}
public enum ImageSize: String, Sendable { case poster = "w342", medium = "w780", backdrop = "w1280", logo = "w500", profile = "w185", original }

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
    struct Named: Decodable { let name: String }
    struct Credits: Decodable {
        struct Cast: Decodable { let id: Int; let name: String; let character: String?; let profile_path: String? }
        struct Crew: Decodable { let id: Int; let name: String; let job: String?; let profile_path: String? }
        let cast: [Cast]?; let crew: [Crew]?
    }
    struct Images: Decodable { struct Logo: Decodable { let file_path: String; let iso_639_1: String?; let vote_average: Double? }; let logos: [Logo]? }
    struct ReleaseDates: Decodable {
        struct Country: Decodable { let iso_3166_1: String; let release_dates: [Entry] }
        struct Entry: Decodable { let certification: String?; let type: Int? }
        let results: [Country]
    }
    struct Ratings: Decodable { struct Country: Decodable { let iso_3166_1: String; let rating: String? }; let results: [Country] }
    struct Region: Decodable { let iso_3166_1: String }
    struct Movie: Decodable {
        let imdb_id: String?; let runtime: Int?; let vote_average: Double?; let genres: [Genre]?
        var release_date: String? = nil; var original_language: String? = nil
        var production_companies: [Named]? = nil; var production_countries: [Region]? = nil
        var credits: Credits? = nil; var release_dates: ReleaseDates? = nil; var images: Images? = nil
        var recommendations: Page? = nil; var similar: Page? = nil
    }
    struct Show: Decodable {
        struct Season: Decodable { let season_number: Int; let episode_count: Int?; let name: String? }
        struct External: Decodable { let imdb_id: String? }
        let vote_average: Double?; let genres: [Genre]?; let seasons: [Season]?; let external_ids: External?; let episode_run_time: [Int]?
        struct Aired: Decodable { let season_number: Int; let episode_number: Int }
        var last_episode_to_air: Aired? = nil
        struct Creator: Decodable { let id: Int; let name: String; let profile_path: String? }
        var first_air_date: String? = nil; var last_air_date: String? = nil; var status: String? = nil
        var number_of_seasons: Int? = nil; var number_of_episodes: Int? = nil; var original_language: String? = nil
        var origin_country: [String]? = nil; var networks: [Named]? = nil; var created_by: [Creator]? = nil
        var credits: Credits? = nil; var content_ratings: Ratings? = nil; var images: Images? = nil
        var recommendations: Page? = nil; var similar: Page? = nil
    }
    struct SeasonBody: Decodable {
        struct E: Decodable { let id: Int; let season_number: Int; let episode_number: Int; let name: String?; let overview: String?; let still_path: String?; let runtime: Int?; var air_date: String? = nil }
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

    static let extrasParams = ["include_image_language": "en,null"]

    public func movie(_ id: Int) async throws -> MovieDetails {
        let params = Self.extrasParams.merging(["append_to_response": "credits,release_dates,images,recommendations,similar"]) { a, _ in a }
        let item: Item = try await get("/movie/\(id)", params, cached: true)
        let m: Movie = try await get("/movie/\(id)", params, cached: true)
        var d = MovieDetails(item: item.catalog(defaultKind: .movie)!, imdbID: m.imdb_id, runtimeMinutes: m.runtime,
                             rating: m.vote_average ?? 0, genres: m.genres?.map(\.name) ?? [])
        var x = TitleExtras()
        x.logoPath = Self.logo(m.images)
        let us = m.release_dates?.results.first { $0.iso_3166_1 == "US" }
        x.certification = (us?.release_dates.sorted { ($0.type ?? 9) == 3 && ($1.type ?? 9) != 3 }.compactMap(\.certification).first { !$0.isEmpty })
        x.cast = Self.cast(m.credits)
        var seen = Set<Int>()
        x.crew = (m.credits?.crew ?? []).filter { $0.job == "Director" && seen.insert($0.id).inserted }
            .map { Person(id: $0.id, name: $0.name, role: "Director", profilePath: $0.profile_path) }
        x.related = Self.related(m.recommendations, m.similar, kind: .movie, excluding: id)
        var info: [InfoLine] = []
        func add(_ label: String, _ value: String?) { if let value, !value.isEmpty { info.append(InfoLine(label: label, value: value)) } }
        add("Released", Self.longDate(m.release_date))
        add("Run Time", m.runtime.flatMap { $0 > 0 ? ($0 >= 60 ? "\($0 / 60) hr \($0 % 60) min" : "\($0) min") : nil })
        add("Rated", x.certification)
        add("Genre", d.genres.joined(separator: ", "))
        add("Director", x.crew.map(\.name).joined(separator: ", "))
        add("Studio", (m.production_companies ?? []).prefix(2).map(\.name).joined(separator: ", "))
        add("Region of Origin", Self.countries((m.production_countries ?? []).map(\.iso_3166_1)))
        add("Original Audio", Self.language(m.original_language))
        x.info = info
        d.extras = x
        return d
    }

    /// A person's movies and shows, best known first (most votes), each once, posters only.
    public func personCredits(_ id: Int) async throws -> [CatalogItem] {
        struct Body: Decodable { let cast: [Item]?; let crew: [Item]? }
        let body: Body = try await get("/person/\(id)/combined_credits", [:], cached: true)
        var seen = Set<String>()
        return ((body.cast ?? []) + (body.crew ?? []))
            .sorted { ($0.vote_count ?? 0) > ($1.vote_count ?? 0) }
            .compactMap { $0.catalog(defaultKind: nil) }
            .filter { $0.posterPath != nil && seen.insert($0.key).inserted }
            .prefix(40).map { $0 }
    }

    static func logo(_ images: Images?) -> String? {
        let usable = (images?.logos ?? []).filter { !$0.file_path.hasSuffix(".svg") && ($0.iso_639_1 == "en" || $0.iso_639_1 == nil) }
        return usable.sorted { a, b in
            if (a.iso_639_1 == "en") != (b.iso_639_1 == "en") { return a.iso_639_1 == "en" }
            return (a.vote_average ?? 0) > (b.vote_average ?? 0)
        }.first?.file_path
    }

    static func cast(_ credits: Credits?) -> [Person] {
        (credits?.cast ?? []).prefix(15).map { Person(id: $0.id, name: $0.name, role: $0.character ?? "", profilePath: $0.profile_path) }
    }

    static func related(_ recommendations: Page?, _ similar: Page?, kind: MediaKind, excluding id: Int) -> [CatalogItem] {
        var seen = Set<Int>([id])
        return ((recommendations?.results ?? []) + (similar?.results ?? []))
            .compactMap { $0.catalog(defaultKind: kind) }
            .filter { $0.posterPath != nil && seen.insert($0.id).inserted }
            .prefix(20).map { $0 }
    }

    static func longDate(_ s: String?) -> String? {
        guard let s else { return nil }
        let inF = DateFormatter(); inF.locale = Locale(identifier: "en_US_POSIX"); inF.dateFormat = "yyyy-MM-dd"
        let outF = DateFormatter(); outF.locale = Locale(identifier: "en_US_POSIX"); outF.dateFormat = "MMM d, yyyy"
        return inF.date(from: s).map(outF.string(from:))
    }

    static func countries(_ codes: [String]) -> String {
        codes.compactMap { Locale(identifier: "en_US").localizedString(forRegionCode: $0) }.joined(separator: ", ")
    }

    static func language(_ code: String?) -> String? {
        code.flatMap { Locale(identifier: "en_US").localizedString(forLanguageCode: $0) }
    }

    public func show(_ id: Int) async throws -> ShowDetails {
        let params = Self.extrasParams.merging(["append_to_response": "external_ids,credits,content_ratings,images,recommendations,similar"]) { a, _ in a }
        let item: Item = try await get("/tv/\(id)", params, cached: true)
        let s: Show = try await get("/tv/\(id)", params, cached: true)
        let seasons = (s.seasons ?? []).map { SeasonSummary(number: $0.season_number, episodeCount: $0.episode_count ?? 0, name: $0.name ?? "Season \($0.season_number)") }
        let ordered = seasons.filter { $0.number > 0 }.sorted { $0.number < $1.number } + seasons.filter { $0.number == 0 }
        var d = ShowDetails(item: item.catalog(defaultKind: .show)!, imdbID: s.external_ids?.imdb_id, seasons: ordered,
                            rating: s.vote_average ?? 0, genres: s.genres?.map(\.name) ?? [], episodeRuntimeMinutes: s.episode_run_time?.first,
                            lastAired: s.last_episode_to_air.map { EpisodeKey(season: $0.season_number, episode: $0.episode_number) })
        var x = TitleExtras()
        x.logoPath = Self.logo(s.images)
        let ratings = s.content_ratings?.results ?? []
        x.certification = (ratings.first { $0.iso_3166_1 == "US" } ?? ratings.first)?.rating.flatMap { $0.isEmpty ? nil : $0 }
        x.cast = Self.cast(s.credits)
        x.crew = (s.created_by ?? []).map { Person(id: $0.id, name: $0.name, role: "Creator", profilePath: $0.profile_path) }
        x.related = Self.related(s.recommendations, s.similar, kind: .show, excluding: id)
        var info: [InfoLine] = []
        func add(_ label: String, _ value: String?) { if let value, !value.isEmpty { info.append(InfoLine(label: label, value: value)) } }
        add("First Aired", Self.longDate(s.first_air_date))
        if s.status == "Ended" || s.status == "Canceled" { add("Last Aired", Self.longDate(s.last_air_date)) }
        add("Status", s.status)
        if let n = s.number_of_seasons {
            let seasons = n == 1 ? "1 season" : "\(n) seasons"
            add("Seasons", s.number_of_episodes.map { "\(seasons), \($0) episode\($0 == 1 ? "" : "s")" } ?? seasons)
        }
        add("Rated", x.certification)
        add("Genre", d.genres.joined(separator: ", "))
        add("Created By", x.crew.map(\.name).joined(separator: ", "))
        add("Network", (s.networks ?? []).prefix(2).map(\.name).joined(separator: ", "))
        add("Region of Origin", Self.countries(s.origin_country ?? []))
        add("Original Audio", Self.language(s.original_language))
        x.info = info
        d.extras = x
        return d
    }

    public func season(show id: Int, number: Int) async throws -> [Episode] {
        let body: SeasonBody = try await get("/tv/\(id)/season/\(number)", [:], cached: true)
        let day = DateFormatter(); day.locale = Locale(identifier: "en_US_POSIX"); day.timeZone = TimeZone(identifier: "UTC"); day.dateFormat = "yyyy-MM-dd"
        return body.episodes.map { Episode(id: $0.id, season: $0.season_number, number: $0.episode_number, title: $0.name ?? "Episode \($0.episode_number)",
                                           overview: $0.overview ?? "", stillPath: $0.still_path, runtimeMinutes: $0.runtime,
                                           airDate: $0.air_date.flatMap(day.date(from:))) }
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
