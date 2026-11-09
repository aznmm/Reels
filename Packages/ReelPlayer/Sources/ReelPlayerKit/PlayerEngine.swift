import SwiftUI
import ReelCore

/// A playback engine that can also draw itself.
@MainActor public protocol PlayerEngine: PlaybackEngine {
    func makeView() -> AnyView
}

/// Returns whichever engine adapter is compiled in (exactly one engine package is linked at a time).
@MainActor public func makeDefaultEngine(log: AppLog) -> any PlayerEngine {
    #if canImport(AetherEngine)
    return AetherPlayerEngine(log: log)
    #elseif canImport(KSPlayer)
    return KSPlayerEngine(log: log)
    #else
    fatalError("No video engine linked; run scripts/use-engine.sh")
    #endif
}

/// Formats a track for menus: "English · AC3 5.1", "Forced".
func trackTitle(name: String, language: String?, codec: String, channels: Int = 0, forced: Bool = false) -> String {
    var parts: [String] = []
    // "und"/"unk" mean unknown: say nothing rather than "Unknown language". Drop auto-made names like "UND (aac)".
    let code = language?.lowercased() ?? ""
    let lang = ["", "und", "unk", "mis", "zxx"].contains(code) ? nil : Locale.current.localizedString(forLanguageCode: code)
    if let lang { parts.append(lang) }
    let n = name.lowercased()
    let autoName = n.isEmpty || n == lang?.lowercased() || (!code.isEmpty && n.hasPrefix(code)) || (!codec.isEmpty && n.contains(codec.lowercased()))
    if !autoName { parts.append(name) }
    var tech = codec.uppercased()
    if channels > 0 { tech += channels == 6 ? " 5.1" : channels == 8 ? " 7.1" : channels == 2 ? " Stereo" : " \(channels)ch" }
    if !codec.isEmpty { parts.append(tech) }
    if forced { parts.append("Forced") }
    return parts.isEmpty ? "Track" : parts.joined(separator: " · ")
}
