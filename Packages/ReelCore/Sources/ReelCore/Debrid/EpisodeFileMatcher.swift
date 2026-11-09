import Foundation

public struct DebridFile: Sendable, Equatable, Codable {
    public let id: Int
    public let path: String
    public let bytes: Int64
    public init(id: Int, path: String, bytes: Int64) { self.id = id; self.path = path; self.bytes = bytes }
}

/// Picks the video file to play inside a torrent. The wrong episode must never play.
public enum EpisodeFileMatcher {
    public static let videoExtensions: Set<String> = ["mkv", "mp4", "m4v", "mov", "avi", "ts", "m2ts", "webm"]

    public static func pick(_ files: [DebridFile], for media: MediaRef, preferredFileName: String?) -> DebridFile? {
        let videos = files.filter { f in
            let lower = f.path.lowercased()
            let ext = (lower as NSString).pathExtension
            return videoExtensions.contains(ext) && !["sample", "trailer", "featurette"].contains { lower.contains($0) }
        }
        if let preferred = preferredFileName?.lowercased(), !preferred.isEmpty,
           let match = videos.first(where: { $0.path.lowercased().hasSuffix(preferred) }) {
            return match
        }
        switch media {
        case .movie:
            return videos.max { $0.bytes < $1.bytes }
        case let .episode(_, _, season, episode):
            return videos.filter { matches($0.path, season: season, episode: episode) }.max { $0.bytes < $1.bytes }
        }
    }

    static func matches(_ path: String, season s: Int, episode e: Int) -> Bool {
        var p = path.lowercased()
        p = p.replacing(/\d{3,4}[pi]/, with: " ")                       // 1080p, 2160p are not episode numbers
        let file = (p as NSString).lastPathComponent

        // S02E05, S2E5, and multi-episode S01E01E02 / S01E01-E02 / S01E01-02
        // Each extra episode must start with "e" or "-" ("S01E02.10bit" is E2 only, not E2-E10).
        for m in p.matches(of: /s(\d{1,2})[ ._-]?e(\d{1,3})((?:[ ._]?(?:-[ ._]?e?|e)\d{1,3})*)(?!\d)/) {
            guard Int(m.1) == s, let first = Int(m.2) else { continue }
            var episodes = [first]
            for extra in m.3.matches(of: /e?(\d{1,3})/) { if let n = Int(extra.1) { episodes.append(n) } }
            if episodes.count > 1, let last = episodes.last, last > first, last - first < 10 {
                if (first...last).contains(e) { return true }
            } else if episodes.first == e {
                return true
            }
        }
        // 2x05
        for m in p.matches(of: /(?:^|\D)(\d{1,2})x(\d{1,3})(?!\d)/) where Int(m.1) == s && Int(m.2) == e { return true }
        // "Season 2/Episode 03.mkv" or "Season 02/E03.mkv"
        // Only for names with no SxxEyy of their own ("Season 1/Show.S01E12.Love 2.mkv" is E12, not E2).
        let folders = p.split(separator: "/").dropLast()
        if file.firstMatch(of: /s\d{1,2}[ ._-]?e\d{1,3}/) == nil, folders.contains(where: { f in f.firstMatch(of: /season[ ._-]?0?(\d{1,2})(?!\d)/).flatMap { Int($0.1) } == s }) {
            for m in file.matches(of: /(?:episode|ep|e)[ ._-]?0*(\d{1,3})(?!\d)/) where Int(m.1) == e { return true }
        }
        return false
    }
}
