import Foundation

public struct PlayButtonModel: Sendable, Equatable {
    public let primaryTitle: String          // "Play", "Resume 42:10", "Play S2 E6", "Resume S2 E5 12:04"
    public let showsPlayFromStart: Bool
    public let resumeProgress: Double?       // non-nil only when 2 ≤ p < 80

    public static func make(progress: Double?, runtimeMinutes: Int?, episode: EpisodeKey?) -> PlayButtonModel {
        let resume = progress.flatMap { (2..<80).contains($0) ? $0 : nil }
        let ep = episode.map { " S\($0.season) E\($0.episode)" } ?? ""
        guard let resume else { return PlayButtonModel(primaryTitle: "Play" + ep, showsPlayFromStart: false, resumeProgress: nil) }
        let time = runtimeMinutes.map { " " + formatTime(resume / 100 * Double($0) * 60) } ?? ""
        return PlayButtonModel(primaryTitle: "Resume" + ep + time, showsPlayFromStart: true, resumeProgress: resume)
    }
}

/// "42:10" under an hour, "1:15:00" otherwise.
public func formatTime(_ seconds: TimeInterval) -> String {
    let s = Int(max(0, seconds))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
