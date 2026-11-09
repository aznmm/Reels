#if canImport(KSPlayer)
// KSPlayer 5.6.2 surface used here (binary xcframework, read from its tvOS .swiftinterface):
//   open class KSOptions { init(); var startPlayTime: Double; var autoSelectEmbedSubtitle: Bool
//                          static var firstPlayerType: MediaPlayerProtocol.Type; static var secondPlayerType: MediaPlayerProtocol.Type? }
//   @MainActor open class KSPlayerLayer { init(url:options:delegate:); var player: MediaPlayerProtocol; @Published state: KSPlayerState
//       let subtitleModel: SubtitleModel (@Published subtitleInfos: [SubtitleInfo]); let subtitleView: MetalSubtitleView
//       func makeUIView() -> UIView; play(); pause(); stop(); seek(time:autoPlay:completion:); select(subtitleInfo:isSecondary:) }
//   KSPlayerLayerDelegate: player(layer:state:), player(layer:currentTime:totalTime:), player(layer:finish:), player(layer:bufferedCount:consumeTime:)
//   KSPlayerState: initialized preparing readyToPlay buffering bufferFinished paused playedToTheEnd error
//   MediaPlayerProtocol: tracks(mediaType:) -> [MediaPlayerTrack]; select(track:)
//   MediaPlayerTrack: trackID: Int32, name, languageCode, isEnabled, mediaType
//   SubtitleInfo: subtitleID: String, name, languageCode, isSelected
// KSMEPlayer (FFmpeg) is forced for every URL. The layer draws subtitles itself (subtitleView).
import AVFoundation
import KSPlayer
import Observation
import SwiftUI
import UIKit
import ReelCore

@Observable @MainActor
public final class KSPlayerEngine: PlayerEngine {
    public let engineName = "KSPlayer 5.6.2"
    public private(set) var status: PlayerStatus = .idle
    public private(set) var currentTime: TimeInterval = 0
    public private(set) var duration: TimeInterval = 0
    public private(set) var audioTracks: [PlayerTrack] = []
    public private(set) var selectedAudioID: Int?
    public private(set) var subtitleTracks: [PlayerTrack] = []
    public private(set) var selectedSubtitleID: Int?
    public private(set) var diagnostics: [String: String] = [:]
    var layer: KSPlayerLayer?

    @ObservationIgnored private let log: AppLog
    @ObservationIgnored private var delegateBox: Delegate?
    @ObservationIgnored private var loadStarted = Date()
    @ObservationIgnored private var stalls = 0
    @ObservationIgnored private var firstFrameLogged = false

    public init(log: AppLog) {
        self.log = log
        KSOptions.firstPlayerType = KSMEPlayer.self
        KSOptions.secondPlayerType = nil
    }

    public func load(url: URL, startAt: TimeInterval) async {
        stop()
        loadStarted = Date(); stalls = 0; firstFrameLogged = false; diagnostics = [:]
        let options = KSOptions()
        options.startPlayTime = startAt
        options.autoSelectEmbedSubtitle = false
        let box = Delegate(owner: self)
        delegateBox = box
        layer = KSPlayerLayer(url: url, options: options, delegate: box)
        layer?.play()
    }

    fileprivate func stateChanged(_ s: KSPlayerState) {
        let mapped: PlayerStatus = switch s {
            case .initialized, .preparing: .loading
            case .readyToPlay, .bufferFinished: .playing
            case .buffering: .buffering
            case .paused: .paused
            case .playedToTheEnd: .ended
            case .error: .failed("KSPlayer error")
            @unknown default: .buffering
        }
        if s == .readyToPlay { refreshTracks() }
        if mapped == .playing, !firstFrameLogged {
            firstFrameLogged = true
            let t = Date().timeIntervalSince(loadStarted)
            diagnostics["firstFrame"] = String(format: "%.1f", t)
            if let video = layer?.player.tracks(mediaType: .video).first(where: \.isEnabled) {
                diagnostics["video"] = "\(video)"
            }
            log.info("player first frame after \(String(format: "%.1f", t)) s; \(diagnostics)")
        }
        if mapped == .buffering, status == .playing { stalls += 1; diagnostics["stalls"] = "\(stalls)" }
        guard mapped != status else { return }
        status = mapped
        log.info("player \(engineName) status \(mapped)")
    }

    fileprivate func timeChanged(_ t: TimeInterval, total: TimeInterval) {
        if abs(t - currentTime) >= 1 || t < currentTime { currentTime = t }
        if total > 0, total != duration { duration = total }
    }

    fileprivate func finished(_ error: Error?) {
        if let error { log.error("player finished with error: \(error)"); status = .failed(error.localizedDescription) }
        else { status = .ended }
    }

    private func refreshTracks() {
        guard let layer else { return }
        let audio = layer.player.tracks(mediaType: .audio)
        audioTracks = audio.map { PlayerTrack(id: Int($0.trackID), title: trackTitle(name: $0.name, language: $0.languageCode, codec: ""), language: $0.languageCode) }
        selectedAudioID = audio.first(where: \.isEnabled).map { Int($0.trackID) }
        let subs = layer.subtitleModel.subtitleInfos
        subtitleTracks = subs.enumerated().map { PlayerTrack(id: $0.offset, title: trackTitle(name: $0.element.name, language: $0.element.languageCode, codec: ""), language: $0.element.languageCode) }
        selectedSubtitleID = subs.firstIndex { $0.isSelected }
    }

    public func play() { layer?.play() }
    public func pause() { layer?.pause() }
    public func seek(to seconds: TimeInterval) async {
        currentTime = seconds
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            guard let layer else { c.resume(); return }
            layer.seek(time: max(0, seconds), autoPlay: true) { _ in c.resume() }
        }
    }
    public func selectAudio(id: Int) {
        guard let layer, let track = layer.player.tracks(mediaType: .audio).first(where: { Int($0.trackID) == id }) else { return }
        layer.player.select(track: track)
        selectedAudioID = id
    }
    public func selectSubtitle(id: Int?) {
        guard let layer else { return }
        let subs = layer.subtitleModel.subtitleInfos
        layer.select(subtitleInfo: id.flatMap { subs.indices.contains($0) ? subs[$0] : nil })
        selectedSubtitleID = id
    }
    public func stop() { layer?.stop(); layer = nil; delegateBox = nil }

    public func makeView() -> AnyView { AnyView(KSSurface(owner: self).ignoresSafeArea()) }

    final class Delegate: KSPlayerLayerDelegate {
        weak var owner: KSPlayerEngine?
        init(owner: KSPlayerEngine) { self.owner = owner }
        func player(layer: KSPlayerLayer, state: KSPlayerState) { owner?.stateChanged(state) }
        func player(layer: KSPlayerLayer, currentTime: TimeInterval, totalTime: TimeInterval) { owner?.timeChanged(currentTime, total: totalTime) }
        func player(layer: KSPlayerLayer, finish error: Error?) { owner?.finished(error) }
        func player(layer: KSPlayerLayer, bufferedCount: Int, consumeTime: TimeInterval) {}
        func playerDidEOF(layer: KSPlayerLayer) {}
        func playerDidReplace(layer: KSPlayerLayer) {}
        func playerDidClear(layer: KSPlayerLayer) {}
    }
}

private struct KSSurface: UIViewRepresentable {
    let owner: KSPlayerEngine
    func makeUIView(context: Context) -> UIView {
        let host = UIView(); host.backgroundColor = .black
        attach(to: host)
        return host
    }
    func updateUIView(_ host: UIView, context: Context) { attach(to: host) }
    private func attach(to host: UIView) {
        guard let layer = owner.layer else { return }
        let view = layer.makeUIView()
        guard view.superview !== host else { return }
        host.subviews.forEach { $0.removeFromSuperview() }
        view.frame = host.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(view)
    }
}
#endif
