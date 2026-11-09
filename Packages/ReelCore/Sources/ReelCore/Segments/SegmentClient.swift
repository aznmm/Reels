import Foundation

/// Intro / recap / credits times for an episode or movie (Kodi carry-over P4, same sources as Umbrella).
public struct PlaybackSegments: Sendable, Equatable {
    public var intro: ClosedRange<Double>?
    public var recaps: [ClosedRange<Double>]
    public var creditsStart: Double?
    public static let none = PlaybackSegments(intro: nil, recaps: [], creditsStart: nil)
}

public struct SegmentClient: Sendable {
    static let maxMedia: Double = 6 * 3600
    static let maxSegment: Double = 30 * 60
    let http: HTTPClient
    let log: AppLog
    public init(http: HTTPClient, log: AppLog) { self.http = http; self.log = log }

    /// Both services in parallel; the first non-empty answer wins per field (IntroDB first). Never throws.
    public func segments(for media: MediaRef) async -> PlaybackSegments {
        let params: [(String, String)] = switch media {
            case let .movie(tmdb, imdb): [("imdb_id", imdb), ("tmdb_id", "\(tmdb)"), ("season", "None"), ("episode", "None")]
            case let .episode(show, imdb, s, e): [("imdb_id", imdb), ("tmdb_id", "\(show)"), ("season", "\(s)"), ("episode", "\(e)")]
        }
        async let a = fetch("https://api.introdb.app/segments", params, milliseconds: false, credits: "outro", single: true)
        async let b = fetch("https://api.theintrodb.org/v4/media", params, milliseconds: true, credits: "credits", single: false)
        let results = await [a, b]
        var out = PlaybackSegments.none
        for r in results {
            if out.intro == nil { out.intro = r.intro }
            if out.recaps.isEmpty { out.recaps = r.recaps }
            if out.creditsStart == nil { out.creditsStart = r.creditsStart }
        }
        log.info("segments \(media.logName): intro=\(out.intro.map { "\($0)" } ?? "-") recaps=\(out.recaps.count) credits=\(out.creditsStart.map { "\(Int($0))" } ?? "-")")
        return out
    }

    private func fetch(_ base: String, _ params: [(String, String)], milliseconds: Bool, credits: String, single: Bool) async -> PlaybackSegments {
        var comps = URLComponents(string: base)!
        comps.queryItems = params.map { URLQueryItem(name: $0.0, value: $0.1) }
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 8
        guard let r = try? await http.send(req), r.isSuccess, let j = jsonObject(r.body) else { return .none }
        let startKey = milliseconds ? "start_ms" : "start_sec", endKey = milliseconds ? "end_ms" : "end_sec"
        func seconds(_ v: Any?) -> Double? {
            guard let n = (v as? NSNumber)?.doubleValue else { return nil }
            let s = milliseconds ? n / 1000 : n
            return s >= 0 && s <= Self.maxMedia ? s : nil
        }
        func segment(_ d: [String: Any]) -> ClosedRange<Double>? {
            guard let s = seconds(d[startKey]), let e = seconds(d[endKey]), e > s, e - s <= Self.maxSegment else { return nil }
            return s...e
        }
        func list(_ v: Any?) -> [[String: Any]] { (v as? [[String: Any]]) ?? ((v as? [String: Any]).map { [$0] } ?? []) }
        let intro = list(j["intro"]).first.flatMap(segment)
        let recaps = list(j["recap"]).compactMap(segment).sorted { $0.lowerBound < $1.lowerBound }
        let creditsStart = list(j[credits]).first.flatMap { seconds($0[startKey]) }
        return PlaybackSegments(intro: intro, recaps: recaps, creditsStart: creditsStart)
    }
}
