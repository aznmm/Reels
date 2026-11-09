import Foundation
import Observation
@testable import ReelCore

@Observable @MainActor
final class FakePlaybackEngine: PlaybackEngine {
    let engineName = "Fake"
    var status: PlayerStatus = .idle
    var currentTime: TimeInterval = 0
    var duration: TimeInterval = 0
    var audioTracks: [PlayerTrack] = []
    var selectedAudioID: Int?
    var subtitleTracks: [PlayerTrack] = []
    var selectedSubtitleID: Int?
    var diagnostics: [String: String] = [:]
    var loads: [(URL, TimeInterval)] = []
    var seeks: [TimeInterval] = []
    var stopped = false
    var stateWhenSeeked: [String] = []
    var onSeek: ((TimeInterval) -> Void)?

    var failURLs: Set<URL> = []
    var durationAfterLoad: TimeInterval?
    func load(url: URL, startAt: TimeInterval) async {
        loads.append((url, startAt))
        if failURLs.contains(url) { status = .failed("boom"); return }
        status = .playing; currentTime = startAt
        if let d = durationAfterLoad { duration = d }
    }
    func play() { status = .playing }
    func pause() { status = .paused }
    func seek(to seconds: TimeInterval) async { seeks.append(seconds); currentTime = seconds; onSeek?(seconds) }
    func selectAudio(id: Int) { selectedAudioID = id }
    func selectSubtitle(id: Int?) { selectedSubtitleID = id }
    func stop() { stopped = true; status = .idle }
}
