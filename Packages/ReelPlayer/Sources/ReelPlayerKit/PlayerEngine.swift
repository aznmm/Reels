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
    let lang = language.flatMap { Locale.current.localizedString(forLanguageCode: $0) }
    if let lang { parts.append(lang) }
    if !name.isEmpty, name.lowercased() != lang?.lowercased() { parts.append(name) }
    var tech = codec.uppercased()
    if channels > 0 { tech += channels == 6 ? " 5.1" : channels == 8 ? " 7.1" : channels == 2 ? " Stereo" : " \(channels)ch" }
    if !codec.isEmpty { parts.append(tech) }
    if forced { parts.append("Forced") }
    return parts.isEmpty ? "Track" : parts.joined(separator: " · ")
}
