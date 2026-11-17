import SwiftUI
import ReelCore
import ReelPlayerKit

/// Full-screen Play: finding → starting → player, or an error. Owns one engine and one controller.
struct PlayFlowView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let request: PlayRequest
    @State private var engine: (any PlayerEngine)?
    @State private var controller: PlayFlowController?
    @State private var attempt = 0
    /// A problem found before any work starts (no Real-Debrid sign-in), shown at once.
    @State private var preflight: PlayFailure?
    /// P5: the next episode, looked up when playback starts.
    @State private var next: PlayRequest?
    /// The root cover can run the start task twice when it swaps in from Choose Source: start each attempt once.
    @State private var startedAttempt = -1
    /// Play Next and the Episodes row switch episodes inside this player (no new full-screen cover).
    @State private var current: PlayRequest?
    private var active: PlayRequest { current ?? request }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let engine, let controller {
                #if os(tvOS)
                PlayerScreen(engine: engine, controller: controller, request: active, next: next,
                             onPlayNext: { if let next { switchTo(next) } }, onPlay: switchTo, onExit: close)
                    .id(active.id)
                    .opacity(controller.state == .playing ? 1 : 0)
                #else
                PhonePlayerScreen(engine: engine, controller: controller, request: active, next: next,
                                  onPlayNext: { if let next { switchTo(next) } }, onPlay: switchTo, onExit: close)
                    .id(active.id)
                    .opacity(controller.state == .playing ? 1 : 0)
                #endif
            }
            switch preflight.map(PlayFlowState.failed) ?? controller?.state {
            case .failed(let f)?:
                ErrorView(message: Self.message(f), actions: Self.actions(f)) { action in
                    switch action {
                    case .retry: attempt += 1
                    case .openSettings: env.selectedTab = .settings; close()
                    case .chooseSource: env.playing = nil; env.choosingSource = active
                    case .back: close()
                    }
                }
            case .playing?:
                EmptyView()
            default:
                loading
            }
        }
        .task(id: attempt) { await start() }
        .onDisappear { NowPlayingMarker.set(false); Task { await controller?.exit() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { Task { await controller?.appWentToBackground() } }
        }
        .onChange(of: controller?.state) { _, state in NowPlayingMarker.set(state == .playing) }
    }

    private var loading: some View {
        ZStack {
            RemoteImage(path: active.backdropPath, size: .backdrop).ignoresSafeArea().overlay(Color.black.opacity(0.55))
            VStack(spacing: 30) {
                ProgressView()
                Text(controller?.state == .starting ? "Starting…" : "Finding the best file…").font(.title3)
                if let until = env.slowDownUntil, until > Date() {
                    Text("Still working: the service asked us to slow down.").foregroundStyle(.secondary)
                }
            }
        }
        .focusable()
        .tvExitCommand { close() }
    }

    private func start() async {
        guard startedAttempt != attempt else { env.log.info("start already running; ignored a second one"); return }
        startedAttempt = attempt
        await controller?.exit()
        #if DEBUG
        let testResolver: (any PlayResolving)? = TestStream.url.map { FixedResolver(url: $0) }
        let reporter: any ScrobbleReporting = TestStream.noScrobble ? NoScrobble() : env.reporter
        #else
        let testResolver: (any PlayResolving)? = nil
        let reporter: any ScrobbleReporting = env.reporter
        #endif
        // Play right after launch (Top Shelf, a fast press) must not beat the sign-in check and say "signed out".
        for _ in 0..<100 where !env.accountsChecked { try? await Task.sleep(for: .milliseconds(100)) }
        if testResolver == nil && !env.rdSignedIn { preflight = .debridNeedsAttention("signed out"); return }
        preflight = nil
        await Task.yield()                     // let the loading screen draw before the engine spins up
        let made = Date()
        let e = engine ?? env.makeEngine()
        if engine == nil { env.log.info("engine ready in \(String(format: "%.2f", Date().timeIntervalSince(made))) s") }
        engine = e
        let c = PlayFlowController(media: active.media, resumeProgress: active.resumeProgress, runtimeMinutes: active.runtimeMinutes,
                                   resolver: testResolver ?? active.chosen.map { ChosenResolver(base: env.resolver, chosen: $0) } ?? env.resolver, engine: e, reporter: reporter, segments: env.segments, log: env.log)
        controller = c
        #if DEBUG
        let noPlayNext = UserDefaults.standard.bool(forKey: "ReelNoPlayNext")   // click test of the bare player
        #else
        let noPlayNext = false
        #endif
        if next == nil && !noPlayNext { Task { next = await env.nextEpisodeRequest(after: active) } }
        env.log.info("Play pressed: \(active.title) (\(active.media.logName)) resume=\(active.resumeProgress.map { String(format: "%.1f%%", $0) } ?? "no")")
        await c.start()
    }

    /// Stop this episode (Trakt saves the spot, unused files are released), then start the other one here.
    private func switchTo(_ r: PlayRequest) {
        env.log.info("switching to \(r.title)")
        let old = controller
        controller = nil
        next = nil
        preflight = nil
        current = r
        Task { await old?.exit(); attempt += 1 }
    }

    private func close() {
        Task { await controller?.exit() }
        dismiss()
    }

    static func message(_ f: PlayFailure) -> String {
        switch f {
        case .noInternet: "No internet connection."
        case let .debridNeedsAttention(reason):
            reason == "signed out" ? "Sign in to Real-Debrid to play. It takes a minute in Settings." : "Real-Debrid needs attention: \(reason)."
        case .sourceUnavailable: "Couldn't reach the source list."
        case .nothingReady: "Nothing is ready on Real-Debrid right now."
        case .blocked: "Real-Debrid has blocked the files for this one (copyright), so it can't play right now."
        case .streamFailed: "This file won't play."
        }
    }

    static func actions(_ f: PlayFailure) -> [ErrorAction] {
        switch f {
        case .noInternet, .sourceUnavailable: [.retry, .back]
        case .debridNeedsAttention: [.openSettings, .back]
        case .nothingReady, .blocked, .streamFailed: [.chooseSource, .back]
        }
    }
}

/// Kodi carry-over R4: a file the install script checks so a reinstall never silently kills a movie.
enum NowPlayingMarker {
    static let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "now-playing")
    static func set(_ playing: Bool) {
        if playing { FileManager.default.createFile(atPath: url.path, contents: Data()) }
        else { try? FileManager.default.removeItem(at: url) }
    }
}
