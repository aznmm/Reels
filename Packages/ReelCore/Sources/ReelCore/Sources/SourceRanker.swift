import Foundation

public struct QualityRules: Sendable, Equatable, Codable {
    public var topResolution: Resolution = .r2160          // .r1080 means "1080p first"
    public var allow720Fallback = true
    public var remuxLimitBytes: Int64 = 40_000_000_000
    public var preferNonDolbyVision = false
    public static let `default` = QualityRules()
    public init() {}
}

public struct RankedCandidate: Sendable, Equatable, Identifiable {
    public let candidate: SourceCandidate
    public let info: ReleaseInfo
    public var id: String { candidate.id }
    public init(candidate: SourceCandidate, info: ReleaseInfo) { self.candidate = candidate; self.info = info }
}

public enum SourceRanker {
    static let excludedSources: Set<ReleaseSource> = [.cam, .telesync, .telecine, .screener]
    static let sourceOrder: [ReleaseSource] = [.remux, .bluray, .webdl, .webrip, .hdtv, .unknown]
    static let gb: Int64 = 1_000_000_000

    public static func rank(_ items: [(SourceCandidate, ReleaseInfo)], rules: QualityRules) -> [RankedCandidate] {
        var kept = items.filter { _, i in
            !excludedSources.contains(i.source) && !i.is3D && i.resolution != .sd && i.codec != .av1
        }
        if kept.contains(where: { $0.1.resolution >= .r1080 }) {
            kept.removeAll { $0.1.resolution == .r720 }
        } else if !rules.allow720Fallback {
            return []
        }
        let groups: [Resolution] = rules.topResolution == .r1080 ? [.r1080, .r2160, .r720] : [.r2160, .r1080, .r720]

        func keys(_ c: SourceCandidate, _ i: ReleaseInfo) -> [Int] {
            let size = i.sizeBytes ?? c.sizeBytes
            let oversizedRemux = i.source == .remux && (size ?? 0) > rules.remuxLimitBytes
            let dvPenalty = rules.preferNonDolbyVision && i.hdr.contains(.dolbyVision)
            let sweet: ClosedRange<Int64>? = switch i.resolution {
                case .r1080: 2 * gb...25 * gb
                case .r2160: 8 * gb...40 * gb
                default: nil
            }
            let outsideSweet = sweet.map { range in size.map { !range.contains($0) } ?? true } ?? false
            return [
                i.foreignAudio ? 1 : 0,   // English first: a dub never beats an English release, even at a higher resolution
                i.likelyBlocked ? 1 : 0,  // then names Real-Debrid's filter lets through, before the 20-file limit runs out
                groups.firstIndex(of: i.resolution) ?? 9,
                oversizedRemux ? 1 : 0,
                dvPenalty ? 1 : 0,
                sourceOrder.firstIndex(of: i.source) ?? 9,
                -(i.seeders ?? c.seeders ?? 0),
                outsideSweet ? 1 : 0,
            ]
        }
        let decorated = kept.enumerated().map { (offset: $0.offset, keys: keys($0.element.0, $0.element.1), item: $0.element) }
        let sorted = decorated.sorted { a, b in
            if a.keys != b.keys { return a.keys.lexicographicallyPrecedes(b.keys) }
            return a.offset < b.offset   // stable
        }
        return sorted.map { RankedCandidate(candidate: $0.item.0, info: $0.item.1) }
    }
}
