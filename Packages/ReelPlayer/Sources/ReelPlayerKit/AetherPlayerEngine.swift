#if canImport(AetherEngine)
// AetherEngine 7.59.0 surface used here (read from the resolved checkout):
//   @MainActor public final class AetherEngine: ObservableObject { public init() throws }
//   func load(url: URL, startPosition: Double? = nil, options: LoadOptions = .init(), ...) async throws -> SourceProbe?
//   func play(), pause(), seek(to: Double) async, stop(resetDisplayCriteria: Bool = true, finalTeardown: Bool? = nil)
//   func selectAudioTrack(index: Int), selectSubtitleTrack(index: Int), clearSubtitle()
//   @Published state: PlaybackState (.idle .loading .playing .paused .seeking .ended .error(String))
//   @Published duration: Double, audioTracks/subtitleTracks: [TrackInfo], activeAudioTrackIndex/activeSubtitleTrackIndex: Int?
//   @Published videoFormat: VideoFormat, audioDelivery: AudioDelivery, hasFirstFrameReadyForDisplay: Bool
//   @Published subtitleCues: [SubtitleCue] (body .text / .richText / .image(SubtitleImage{cgImage, position}))
//   @Published sourceVideoWidth: Int32
//   let clock: PlaybackClock (@Published currentTime ~10 Hz)
//   TrackInfo: id, name, codec, language, channels, isForced, isDefault
//   AetherPlayerSurface(engine:) is the SwiftUI view. LoadOptions(matchContentEnabled: true) is the default.
import AetherEngine
import Combine
import Observation
import SwiftUI
import ReelCore

@Observable @MainActor
public final class AetherPlayerEngine: PlayerEngine {
    public let engineName = "AetherEngine 7.59.0"
    public private(set) var status: PlayerStatus = .idle
    public private(set) var currentTime: TimeInterval = 0
    public private(set) var duration: TimeInterval = 0
    public private(set) var audioTracks: [PlayerTrack] = []
    public private(set) var selectedAudioID: Int?
    public private(set) var subtitleTracks: [PlayerTrack] = []
    public private(set) var selectedSubtitleID: Int?
    public private(set) var diagnostics: [String: String] = [:]
    var cues: [OverlayCue] = []

    @ObservationIgnored private let log: AppLog
    @ObservationIgnored private var engine: AetherEngine?
    @ObservationIgnored private var bag = Set<AnyCancellable>()
    @ObservationIgnored private var loadStarted = Date()
    @ObservationIgnored private var stalls = 0
    @ObservationIgnored private var userTouchedSubtitles = false
    @ObservationIgnored private var audioChosen = false
    @ObservationIgnored private var forcedTracks = Set<Int>()

    public init(log: AppLog) {
        self.log = log
        do { engine = try AetherEngine() } catch {
            log.error("AetherEngine init failed: \(error)")
            status = .failed("Player could not start")
        }
        bind()
    }

    private func bind() {
        guard let engine else { return }
        engine.$state.receive(on: DispatchQueue.main).sink { [weak self] s in self?.apply(s) }.store(in: &bag)
        engine.$duration.receive(on: DispatchQueue.main).sink { [weak self] d in self?.duration = d }.store(in: &bag)
        engine.clock.$currentTime.receive(on: DispatchQueue.main).sink { [weak self] t in
            guard let self else { return }
            if abs(t - self.currentTime) >= 1 || t < self.currentTime { self.currentTime = t }
        }.store(in: &bag)
        engine.$audioTracks.receive(on: DispatchQueue.main).sink { [weak self] tracks in
            guard let self else { return }
            self.audioTracks = tracks.map { PlayerTrack(id: $0.id, title: trackTitle(name: $0.name, language: $0.language, codec: $0.codec, channels: $0.channels), language: $0.language) }
            self.chooseEnglishAudio()
        }.store(in: &bag)
        engine.$activeAudioTrackIndex.receive(on: DispatchQueue.main).sink { [weak self] i in self?.selectedAudioID = i }.store(in: &bag)
        engine.$subtitleTracks.receive(on: DispatchQueue.main).sink { [weak self] tracks in
            guard let self else { return }
            self.subtitleTracks = tracks.map { PlayerTrack(id: $0.id, title: trackTitle(name: $0.name, language: $0.language, codec: $0.codec, forced: $0.isForced), language: $0.language) }
            self.forcedTracks = Set(tracks.filter(\.isForced).map(\.id))
            self.autoSelectForcedSubtitles(tracks)
        }.store(in: &bag)
        engine.$activeSubtitleTrackIndex.receive(on: DispatchQueue.main).sink { [weak self] i in self?.selectedSubtitleID = i }.store(in: &bag)
        engine.$subtitleCues.receive(on: DispatchQueue.main).sink { [weak self, weak engine] cues in
            let width = CGFloat(engine?.sourceVideoWidth ?? 0)
            self?.cues = cues.compactMap { cue in
                switch cue.body {
                case let .image(img): .image(id: cue.id, img.cgImage, sourceWidth: width)
                default: cue.text.map { .text(id: cue.id, $0) }
                }
            }
        }.store(in: &bag)
        engine.$videoFormat.receive(on: DispatchQueue.main).sink { [weak self] f in self?.diagnostics["video"] = "\(f)" }.store(in: &bag)
        engine.$audioDelivery.receive(on: DispatchQueue.main).sink { [weak self] a in self?.diagnostics["audio"] = a.rawValue }.store(in: &bag)
        engine.$hasFirstFrameReadyForDisplay.receive(on: DispatchQueue.main).sink { [weak self] ready in
            guard let self, ready else { return }
            let s = Date().timeIntervalSince(self.loadStarted)
            self.diagnostics["firstFrame"] = String(format: "%.1f", s)
            self.log.info("player first frame after \(String(format: "%.1f", s)) s; \(self.diagnostics)")
        }.store(in: &bag)
    }

    /// Kodi carry-over P6: English audio whenever the file has it (once per file; the panel can still change it).
    private func chooseEnglishAudio() {
        guard !audioChosen, !audioTracks.isEmpty else { return }
        audioChosen = true
        if let id = AudioLanguage.englishTrack(in: audioTracks, active: engine?.activeAudioTrackIndex) {
            engine?.selectAudioTrack(index: id)
            log.info("player: English audio (track \(id) of \(audioTracks.count))")
        }
    }

    /// Kodi carry-over P1: subtitles stay off, except an English forced track (the audio is English when the file has it).
    private func autoSelectForcedSubtitles(_ tracks: [TrackInfo]) {
        guard !userTouchedSubtitles, engine?.activeSubtitleTrackIndex == nil else { return }
        if let forced = tracks.first(where: { $0.isForced && $0.language?.lowercased().hasPrefix("en") == true }) {
            engine?.selectSubtitleTrack(index: forced.id)
            log.info("player: forced subtitles on (\(forced.language ?? "?"))")
        }
    }

    private func apply(_ s: PlaybackState) {
        let mapped: PlayerStatus = switch s {
            case .idle: .idle
            case .loading: .loading
            case .playing: .playing
            case .paused: .paused
            case .seeking: .buffering
            case .ended: .ended
            case let .error(message): .failed(message)
            @unknown default: .buffering
        }
        if mapped == status { return }
        if mapped == .buffering, status == .playing { stalls += 1; diagnostics["stalls"] = "\(stalls)" }
        status = mapped
        log.info("player \(engineName) status \(mapped)")
    }

    public func load(url: URL, startAt: TimeInterval) async {
        guard let engine else { return }
        loadStarted = Date(); stalls = 0; userTouchedSubtitles = false; audioChosen = false
        diagnostics = [:]
        stopped = false
        loads += 1
        let mine = loads
        do {
            _ = try await engine.load(url: url, startPosition: startAt > 0 ? startAt : nil, options: LoadOptions(matchContentEnabled: true))
            guard mine == loads else { log.info("player: an older load finished late; ignored"); return }   // timed out and replaced
            guard !stopped else { engine.stop(); log.info("player load finished after stop; not playing"); return }
            engine.play()
        } catch is CancellationError {
            log.info("player load cancelled")
        } catch {
            log.error("player load failed: \(error)")
            status = .failed(error.localizedDescription)
        }
    }

    public func play() { engine?.play() }
    public func pause() { engine?.pause() }
    public func seek(to seconds: TimeInterval) async {
        currentTime = seconds
        await engine?.seek(to: max(0, seconds))
    }
    public func selectAudio(id: Int) { engine?.selectAudioTrack(index: id) }
    public func selectSubtitle(id: Int?) {
        userTouchedSubtitles = true
        if let id { engine?.selectSubtitleTrack(index: id) } else { engine?.clearSubtitle(); cues = [] }
    }
    /// Set by stop(); a load still in flight when Back is pressed must not start playing afterwards.
    private var stopped = false
    private var loads = 0
    public func stop() { stopped = true; engine?.stop() }

    public func makeView() -> AnyView {
        guard let engine else { return AnyView(Color.black) }
        return AnyView(AetherSurfaceView(engine: engine, owner: self))
    }
}

private struct AetherSurfaceView: View {
    let engine: AetherEngine
    let owner: AetherPlayerEngine
    var body: some View {
        ZStack {
            Color.black
            AetherPlayerSurface(engine: engine)
            SubtitleOverlay(cues: owner.cues)
        }
        .ignoresSafeArea()
    }
}
#endif
