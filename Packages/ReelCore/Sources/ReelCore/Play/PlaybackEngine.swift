import Foundation
import Observation

public struct PlayerTrack: Sendable, Equatable, Identifiable {
    public let id: Int
    public let title: String
    public let language: String?
    public init(id: Int, title: String, language: String?) { self.id = id; self.title = title; self.language = language }
}

/// Kodi carry-over P6: audio in English whenever the file has an English track.
public enum AudioLanguage {
    static func isEnglish(_ t: PlayerTrack) -> Bool {
        let l = t.language?.lowercased() ?? ""
        if ["en", "eng", "english"].contains(l) || l.hasPrefix("en-") { return true }
        return (l.isEmpty || l == "und") && t.title.lowercased().contains("english")
    }

    /// The English track to switch to, or nil when the playing track is English already or there is none.
    public static func englishTrack(in tracks: [PlayerTrack], active: Int?) -> Int? {
        let current = active.flatMap { id in tracks.first { $0.id == id } } ?? tracks.first
        if let current, isEnglish(current) { return nil }
        return tracks.first(where: isEnglish)?.id
    }
}

public enum PlayerStatus: Sendable, Equatable { case idle, loading, playing, paused, buffering, ended, failed(String) }

/// Engine-agnostic player, so the play flow is testable without an engine.
@MainActor public protocol PlaybackEngine: AnyObject, Observable {
    var engineName: String { get }
    var status: PlayerStatus { get }
    var currentTime: TimeInterval { get }
    var duration: TimeInterval { get }             // 0 until known
    var audioTracks: [PlayerTrack] { get }
    var selectedAudioID: Int? { get }
    var subtitleTracks: [PlayerTrack] { get }
    var selectedSubtitleID: Int? { get }
    var diagnostics: [String: String] { get }      // video format, HDR mode, audio delivery, first-frame seconds, stall count
    func load(url: URL, startAt: TimeInterval) async
    func play()
    func pause()
    func seek(to seconds: TimeInterval) async
    func selectAudio(id: Int)
    func selectSubtitle(id: Int?)                  // nil = subtitles off
    func stop()
}
