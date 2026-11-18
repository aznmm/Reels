#if os(tvOS)
import SwiftUI
import UIKit
import ReelCore
import ReelPlayerKit

/// The player, three layers like Apple's:
/// - Nothing on screen: click skips the intro/recap when that card is up (else shows the controls), left/right ±10 s,
///   up or down shows the controls, Back exits.
/// - Controls: progress bar (left/right ±10 s, swipe to scrub, click to jump there), −10 / Play-Pause / +10, and
///   Subtitles & Audio bottom-right (the only way into subtitles). Back hides them.
/// - Down again: Episodes (shows) and Info under the controls. Back goes up one level.
struct PlayerScreen: View {
    @Environment(AppEnvironment.self) private var env
    let engine: any PlayerEngine
    let controller: PlayFlowController
    let request: PlayRequest
    /// P5: the next episode (nil for movies and the last episode).
    var next: PlayRequest? = nil
    var onPlayNext: () -> Void = {}
    /// Another episode picked in the Episodes row.
    var onPlay: (PlayRequest) -> Void = { _ in }
    let onExit: () -> Void

    enum Mode { case hidden, controls, more, subtitles }
    enum MoreTab: Hashable { case episodes, info }
    enum Control: Hashable { case bar, back10, playPause, forward10, subtitles, skip, playNext, watchCredits, tab(MoreTab), episode(Int) }

    @State private var mode: Mode = .hidden
    @State private var tab: MoreTab = .info
    @FocusState private var focus: Control?
    @FocusState private var surfaceFocused: Bool
    @State private var hideTask: Task<Void, Never>?
    @State private var flashTask: Task<Void, Never>?
    /// Nothing on screen: the bar shows for a moment after ±10 s.
    @State private var flashBar = false
    @State private var scrubTarget: Double?
    @State private var scrubBase: Double = 0
    @State private var playNextDismissed = false
    @State private var countdown = 10
    @State private var more = PlayerMoreContent()
    /// Hold left / right / the centre: fast rewind or forward until Play/Pause or a click (signed speed, × real time).
    @State private var scanSpeed = 0
    @State private var scanTarget: Double?
    @State private var scanTask: Task<Void, Never>?
    @State private var scanSeeking = false
    /// The press being held (kept a moment after release): letting go must not also count as a click or a ±10 s.
    @State private var heldPress: UIPress.PressType?
    private static let scanSpeeds = [-64, -32, -16, -8, -4, 4, 8, 16, 32, 64]

    var body: some View {
        ZStack {
            engine.makeView()
            Button(action: surfaceClicked) { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity) }
                .buttonStyle(InvisibleButtonStyle())
                .focused($surfaceFocused)
                .disabled(mode != .hidden || showingPlayNext)
                .tvMoveCommand(perform: surfaceMoved)
                .accessibilityLabel("Video")
            if engine.status == .paused && mode == .hidden && scanSpeed == 0 {
                Image(systemName: "pause.fill").font(.system(size: 40)).foregroundStyle(.white.opacity(0.9))
                    .padding(30).background(.black.opacity(0.35), in: Circle()).transition(.opacity)
            }
            if mode == .hidden && (flashBar || engine.status == .paused || scanSpeed != 0) {
                passiveBar.frame(maxHeight: .infinity, alignment: .bottom).transition(.opacity).allowsHitTesting(false)
            }
            if scanSpeed != 0 { scanBadge.transition(.opacity).allowsHitTesting(false) }
            if mode == .controls || mode == .more {
                controls.frame(maxHeight: .infinity, alignment: .bottom).transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if mode == .hidden || mode == .controls { cards }
            if mode == .subtitles {
                InfoPanel(engine: engine, close: closeSubtitles)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 80).padding(.bottom, 60)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            ScrubGesture { dx in
                guard mode == .controls, focus == .bar, engine.duration > 0, abs(dx) > 30 || scrubTarget != nil else { return }
                if scrubTarget == nil { scrubBase = engine.currentTime }
                scrubTarget = min(max(0, scrubBase + dx / 1920 * engine.duration * 0.3), engine.duration - 1)
                keepControlsUp()
            }
            .allowsHitTesting(false)
            HoldPresses(canHold: { holdDirection($0) != nil }, onHold: held, onRelease: released)
                .allowsHitTesting(false)
        }
        .tvPlayPauseCommand(perform: togglePlay)
        .tvExitCommand(perform: backPressed)
        .animation(.easeInOut(duration: 0.25), value: controller.skipPrompt)
        .animation(.easeInOut(duration: 0.3), value: showingPlayNext)
        .animation(.easeInOut(duration: 0.25), value: mode)
        .animation(.easeInOut(duration: 0.2), value: flashBar)
        .onAppear { surfaceFocused = true }
        .task { more = await PlayerMoreContent.load(request, env: env) }
        .onChange(of: focus) { _, f in focusChanged(f) }
        .onChange(of: showingPlayNext) { _, on in
            guard mode == .hidden else { return }
            Task { try? await Task.sleep(for: .milliseconds(80)); if on { focus = .playNext } else { surfaceFocused = true } }
        }
        .onChange(of: controller.skipPrompt) { _, p in
            if let p { controller.log.info("\(p.label) card up at \(Int(engine.currentTime)) s") }
        }
        .onChange(of: engine.status) { _, status in
            controller.engineStatusChanged()
            if status == .playing && mode == .controls { keepControlsUp() }
            // Don't leave a black screen when the file ends.
            if status == .ended {
                if next != nil && !playNextDismissed { controller.log.info("Play Next: episode ended"); onPlayNext(); return }
                Task { try? await Task.sleep(for: .seconds(1.5)); onExit() }
            }
        }
    }

    // MARK: layers

    private var passiveBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(request.title).font(.callout.weight(.semibold)).lineLimit(1)
            ProgressControl(engine: engine, scrubTarget: scanTarget, focused: false)
        }
        .padding(.horizontal, 80).padding(.top, 50).padding(.bottom, 40)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    private var scanBadge: some View {
        HStack(spacing: 12) {
            Image(systemName: scanSpeed > 0 ? "forward.fill" : "backward.fill")
            Text("\(abs(scanSpeed))×").monospacedDigit()
        }
        .font(.title3.weight(.semibold)).foregroundStyle(.white)
        .padding(.horizontal, 30).padding(.vertical, 16)
        .background(.black.opacity(0.45), in: Capsule())
        .accessibilityLabel(scanSpeed > 0 ? "Fast forward \(scanSpeed)×" : "Rewind \(-scanSpeed)×")
    }

    /// Apple TV-style, a slim strip at the bottom (about a quarter of the screen): title, a thin progress line,
    /// small glass buttons (transport centred, Subtitles right), then small text tabs. Episodes / Info open a short row under them.
    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(more.heading.isEmpty ? request.title : more.heading).font(.callout.weight(.semibold)).lineLimit(1)
                if !more.subheading.isEmpty { Text(more.subheading).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1) }
            }
            Button(action: barClicked) { ProgressControl(engine: engine, scrubTarget: scrubTarget, focused: focus == .bar) }
                .buttonStyle(InvisibleButtonStyle())
                .focused($focus, equals: .bar)
                .tvMoveCommand { d in if (d == .left || d == .right) && scrubTarget == nil { seek(d == .left ? -10 : 10) } }
                .accessibilityLabel("Progress")
            ZStack {
                HStack(spacing: 20) {
                    round("gobackward.10", "Back 10 seconds", .back10, size: 46) { seek(-10) }
                    round(engine.status == .paused ? "play.fill" : "pause.fill", engine.status == .paused ? "Play" : "Pause", .playPause, size: 56) { togglePlay() }
                    round("goforward.10", "Forward 10 seconds", .forward10, size: 46) { seek(10) }
                }
                HStack {
                    Spacer()
                    Button(action: openSubtitles) {
                        Label(engine.subtitleTracks.isEmpty ? "Audio" : engine.selectedSubtitleID == nil ? "Subtitles Off" : "Subtitles On",
                              systemImage: engine.selectedSubtitleID == nil ? "captions.bubble" : "captions.bubble.fill")
                    }
                    .buttonStyle(PillStyle(selected: false))
                    .focused($focus, equals: .subtitles)
                }
            }
            .tvFocusSection()
            HStack(spacing: 6) {
                if more.show != nil { tabButton("Episodes", .episodes) }
                tabButton("Info", .info)
            }
            .frame(maxWidth: .infinity, alignment: .leading)   // full width so Down from any button lands here
            .tvFocusSection()
            .defaultFocus($focus, more.show != nil ? .tab(.episodes) : .tab(.info), priority: .userInitiated)
            if mode == .more {
                Group {
                    if tab == .episodes && more.show != nil { episodesRow } else { infoView }
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 80).padding(.top, 40).padding(.bottom, 32)
        .background(LinearGradient(colors: mode == .more ? [.clear, .black.opacity(0.8), .black.opacity(0.9)]
                                                         : [.clear, .black.opacity(0.7)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    /// Kodi carry-over P4/P5, Netflix-style. Skip Intro / Recap: one button bottom-right; with nothing else on screen a click presses it,
    /// so it shows white. Up Next at the credits: Watch Credits and Next Episode (filling up as it counts down);
    /// it takes the focus, Back or Watch Credits keeps watching.
    @ViewBuilder private var cards: some View {
        let bottom: CGFloat = mode == .controls ? 280 : 70
        if showingPlayNext, let next {
            VStack(alignment: .trailing, spacing: 14) {
                Text(upNextLine(next)).font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                    .shadow(color: .black.opacity(0.6), radius: 6)
                HStack(spacing: 18) {
                    Button("Watch Credits") { dismissPlayNext() }
                        .buttonStyle(NetflixStyle(armed: false))
                        .focused($focus, equals: .watchCredits)
                    Button(action: onPlayNext) { Label("Next Episode", systemImage: "play.fill") }
                        .buttonStyle(NetflixStyle(armed: false, fill: Double(10 - countdown) / 10))
                        .focused($focus, equals: .playNext)
                }
                .tvMoveCommand { d in if d == .up && mode == .hidden { showControls() } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 90).padding(.bottom, bottom)
            .transition(.move(edge: .trailing).combined(with: .opacity))
            .task {
                // Default action is Play (Umbrella playnext theme 3): count down, then play the next episode.
                controller.log.info("Play Next card at \(Int(engine.currentTime))/\(Int(engine.duration)) s")
                var i = 10
                while i > 0 {
                    countdown = i
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { return }
                    if engine.status != .paused { i -= 1 }      // paused during the credits: hold the count
                }
                countdown = 0
                controller.log.info("Play Next: countdown finished")
                onPlayNext()
            }
        } else if let prompt = controller.skipPrompt {
            Button { skip() } label: { Label(prompt.label, systemImage: "forward.end.fill") }
                .buttonStyle(NetflixStyle(armed: mode == .hidden))
                .disabled(mode == .hidden)
                .focused($focus, equals: .skip)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 90).padding(.bottom, bottom)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    private func upNextLine(_ next: PlayRequest) -> String {
        var parts = ["Up Next"]
        if case let .episode(_, _, s, e) = next.media { parts.append("S\(s) E\(e)") }
        if let t = next.subtitle { parts.append(t) }
        return parts.joined(separator: " · ")
    }

    private func dismissPlayNext() {
        controller.log.info("Play Next: watching the credits")
        playNextDismissed = true
        if mode == .hidden { Task { try? await Task.sleep(for: .milliseconds(80)); surfaceFocused = true } }
    }

    private var episodesRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 28) {
                    ForEach(more.episodes) { e in
                        let current = EpisodeKey(season: e.season, episode: e.number) == more.current
                        VStack(alignment: .leading, spacing: 8) {
                            Button { playEpisode(e) } label: {
                                RemoteImage(path: e.stillPath, size: .medium)
                                    .frame(width: 240, height: 135)
                                    .overlay(alignment: .topLeading) {
                                        if current {
                                            Text("Now Playing").font(.system(size: 17, weight: .bold))
                                                .padding(.horizontal, 10).padding(.vertical, 4)
                                                .background(.black.opacity(0.75), in: Capsule()).padding(8)
                                        }
                                    }
                            }
                            .buttonStyle(.card)
                            .focused($focus, equals: .episode(e.number))
                            .accessibilityLabel("E\(e.number) · \(e.title)")
                            Text("E\(e.number) · \(e.title)").font(.caption2).lineLimit(1).frame(width: 240, alignment: .leading)
                        }
                        .id(e.number)
                    }
                }
                .padding(.vertical, 16)
            }
            .scrollClipDisabled()
            .onAppear { if let c = more.current { proxy.scrollTo(c.episode, anchor: .leading) } }
        }
        .tvFocusSection()
        .defaultFocus($focus, more.current.map { .episode($0.episode) }, priority: .userInitiated)
    }

    private var infoView: some View {
        HStack(alignment: .top, spacing: 60) {
            Text(more.overview.isEmpty ? "No description." : more.overview)
                .font(.caption).lineLimit(4).frame(maxWidth: 900, alignment: .leading)
            LazyVGrid(columns: [GridItem(.fixed(300), spacing: 30, alignment: .topLeading), GridItem(.fixed(300), alignment: .topLeading)],
                      alignment: .leading, spacing: 12) {
                ForEach(more.facts, id: \.label) { f in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(f.label).font(.system(size: 17, weight: .bold)).foregroundStyle(.secondary)
                        Text(f.value).font(.caption2).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
        .frame(height: 170, alignment: .top)
    }

    private func round(_ icon: String, _ label: String, _ id: Control, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon) }
            .buttonStyle(RoundStyle(size: size))
            .focused($focus, equals: id)
            .accessibilityLabel(label)
    }

    private func tabButton(_ title: String, _ t: MoreTab) -> some View {
        Button(title) { if t == .episodes, let c = more.current { focus = .episode(c.episode) } }
            .buttonStyle(TabStyle(selected: mode == .more && tab == t))
            .focused($focus, equals: .tab(t))
    }

    // MARK: remote

    private func surfaceClicked() {
        if heldPress == .select {
            return
        } else if scanSpeed != 0 {
            endScan()
        } else if showingPlayNext {
            onPlayNext()
        } else if controller.skipPrompt != nil {
            skip()
        } else if engine.status == .paused {
            togglePlay()                       // like Apple's player: a click resumes a paused video
        } else {
            showControls()
        }
    }

    private func surfaceMoved(_ direction: MoveCommandDirection) {
        if (heldPress == .leftArrow && direction == .left) || (heldPress == .rightArrow && direction == .right) { return }
        if scanSpeed != 0 {                     // while scanning, left / right change the speed
            if direction == .left || direction == .right { changeScan(direction == .left ? -1 : 1) }
            return
        }
        switch direction {
        case .left, .right: seek(direction == .left ? -10 : 10); flash()
        case .up, .down: showControls()
        @unknown default: break
        }
    }

    private func barClicked() {
        if heldPress == .select {
            return
        } else if scanSpeed != 0 {
            endScan()
        } else if let target = scrubTarget {
            scrubTarget = nil
            Task { await engine.seek(to: target) }
        } else {
            togglePlay()
        }
        keepControlsUp()
    }

    /// Back steps out one level: Episodes/Info → controls → video → exit. Never quits a video by accident.
    private func backPressed() {
        if scanSpeed != 0 { endScan(); return }
        switch mode {
        case .subtitles: closeSubtitles()
        case .more: withAnimation { mode = .controls }; focus = .playPause; keepControlsUp()
        case .controls: if scrubTarget != nil { scrubTarget = nil } else { hideControls() }
        case .hidden:
            if showingPlayNext { dismissPlayNext(); return }   // keep watching the credits
            onExit()
        }
    }

    private func focusChanged(_ f: Control?) {
        switch f {
        case let .tab(t)?:
            tab = t
            if mode != .more { mode = .more }
        case .episode?, nil: break
        default:
            if mode == .more { mode = .controls }
        }
        if f != .bar { scrubTarget = nil }
        keepControlsUp()
    }

    // MARK: actions

    private func skip() {
        controller.log.info("skip pressed at \(Int(engine.currentTime)) s")
        Task { await controller.skip() }
        if mode == .controls { hideControls() }
    }

    private func seek(_ delta: Double) {
        Task { await engine.seek(to: min(max(0, engine.currentTime + delta), max(0, engine.duration - 1))) }
        keepControlsUp()
    }

    private func togglePlay() {
        if scanSpeed != 0 { endScan(); return }
        if engine.status == .playing {
            engine.pause(); Task { await controller.userPaused() }
        } else {
            engine.play(); Task { await controller.userResumed() }
        }
        keepControlsUp()
    }

    // MARK: fast rewind / forward

    /// Which way a press-and-hold scans, or nil when a hold means nothing here (it then stays a normal click).
    private func holdDirection(_ press: UIPress.PressType) -> Int? {
        guard engine.duration > 0, !showingPlayNext else { return nil }
        switch (mode, press) {
        case (.hidden, .leftArrow): return -1
        case (.hidden, .rightArrow), (.hidden, .select): return 1
        case (.controls, .leftArrow) where focus == .bar: return -1
        case (.controls, .rightArrow) where focus == .bar: return 1
        case (.controls, .select) where focus == .back10: return -1
        case (.controls, .select) where focus == .bar || focus == .playPause || focus == .forward10: return 1
        default: return nil
        }
    }

    private func held(_ press: UIPress.PressType) {
        guard let dir = holdDirection(press) else { return }
        heldPress = press
        if mode == .controls { hideControls() }
        if scanSpeed != 0 { changeScan(dir); return }
        scanTarget = engine.currentTime
        scanSpeed = dir > 0 ? 4 : -4
        if engine.status == .playing { engine.pause(); Task { await controller.userPaused() } }
        controller.log.info("scan \(scanSpeed)× from \(Int(engine.currentTime)) s")
        scanTask?.cancel()
        scanTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, scanSpeed != 0, let at = scanTarget else { return }
                let end = max(0, engine.duration - 1)
                let next = min(max(0, at + Double(scanSpeed) * 0.25), end)
                scanTarget = next
                if !scanSeeking {                // one seek at a time, so the picture keeps up on a slow stream
                    scanSeeking = true
                    Task { await engine.seek(to: next); scanSeeking = false }
                }
                if next <= 0 || next >= end { endScan(); return }
            }
        }
    }

    private func released(_ press: UIPress.PressType) {
        guard heldPress == press else { return }
        Task { try? await Task.sleep(for: .milliseconds(400)); if heldPress == press { heldPress = nil } }
    }

    /// Right: faster forward / slower rewind; left the other way (through 4× into the other direction).
    private func changeScan(_ dir: Int) {
        let speeds = Self.scanSpeeds
        let i = speeds.firstIndex(of: scanSpeed) ?? speeds.count / 2
        scanSpeed = speeds[min(max(0, i + dir), speeds.count - 1)]
    }

    /// Play from where the scan got to.
    private func endScan() {
        scanTask?.cancel(); scanTask = nil
        let target = scanTarget
        scanSpeed = 0; scanTarget = nil
        controller.log.info("scan ended at \(Int(target ?? engine.currentTime)) s")
        Task {
            if let target { await engine.seek(to: target) }
            engine.play()
            await controller.userResumed()
        }
    }

    private func openSubtitles() {
        hideTask?.cancel()
        mode = .subtitles
    }

    private func closeSubtitles() {
        mode = .controls
        Task { try? await Task.sleep(for: .milliseconds(80)); focus = .subtitles; keepControlsUp() }
    }

    private func playEpisode(_ e: Episode) {
        let key = EpisodeKey(season: e.season, episode: e.number)
        guard let show = more.show, let imdb = more.imdb, key != more.current else { hideControls(); return }
        controller.log.info("Episodes row: play S\(e.season) E\(e.number)")
        Task { onPlay(await env.episodeRequest(show: show, imdb: imdb, key: key, episodeTitle: e.title, backdropPath: request.backdropPath)) }
    }

    private func showControls() {
        mode = .controls
        Task { try? await Task.sleep(for: .milliseconds(80)); focus = .playPause; keepControlsUp() }
    }

    private func hideControls() {
        hideTask?.cancel(); scrubTarget = nil
        mode = .hidden
        Task { try? await Task.sleep(for: .milliseconds(80)); if showingPlayNext { focus = .playNext } else { surfaceFocused = true } }
    }

    /// The controls hide after 6 s without a press while the video plays; Episodes/Info and a paused video stay up.
    private func keepControlsUp() {
        hideTask?.cancel()
        guard mode == .controls else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, mode == .controls, scrubTarget == nil, engine.status == .playing else { return }
            hideControls()
        }
    }

    private func flash() {
        flashBar = true
        flashTask?.cancel()
        flashTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { flashBar = false }
        }
    }

    private var showingPlayNext: Bool {
        next != nil && !playNextDismissed && (mode == .hidden || mode == .controls) && scrubTarget == nil && controller.creditsReached
    }
}

/// What the Episodes and Info tabs show: the season's episodes and a few facts, from TMDb (cached).
struct PlayerMoreContent {
    var heading = ""
    var subheading = ""
    var overview = ""
    var facts: [InfoLine] = []
    var episodes: [Episode] = []
    var current: EpisodeKey?
    var show: ShowDetails?
    var imdb: String?

    @MainActor static func load(_ request: PlayRequest, env: AppEnvironment) async -> PlayerMoreContent {
        var c = PlayerMoreContent()
        switch request.media {
        case let .episode(showID, imdb, s, e):
            guard let show = try? await env.tmdb.show(showID) else { return c }
            let episodes = (try? await env.tmdb.season(show: showID, number: s)) ?? []
            let episode = episodes.first { $0.number == e }
            c.heading = show.item.title
            c.subheading = "Season \(s), Episode \(e)" + (episode.map { " · \($0.title)" } ?? "")
            c.overview = (episode?.overview).flatMap { $0.isEmpty ? nil : $0 } ?? show.item.overview
            c.facts = show.extras.info.filter { ["First Aired", "Network", "Genre", "Rated"].contains($0.label) }
            if !show.extras.cast.isEmpty { c.facts.append(InfoLine(label: "Starring", value: show.extras.cast.prefix(4).map(\.name).joined(separator: ", "))) }
            c.episodes = episodes; c.current = EpisodeKey(season: s, episode: e); c.show = show; c.imdb = imdb
        case let .movie(tmdb, _):
            guard let m = try? await env.tmdb.movie(tmdb) else { return c }
            c.heading = m.item.title
            c.subheading = m.extras.info.filter { ["Released", "Run Time", "Rated"].contains($0.label) }.map(\.value).joined(separator: " · ")
            c.overview = m.item.overview
            c.facts = m.extras.info.filter { ["Genre", "Director", "Studio"].contains($0.label) }
            if !m.extras.cast.isEmpty { c.facts.append(InfoLine(label: "Starring", value: m.extras.cast.prefix(4).map(\.name).joined(separator: ", "))) }
        }
        return c
    }
}

struct InvisibleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// −10 / Play-Pause / +10: small glass circles, white when focused (Apple TV player).
private struct RoundStyle: ButtonStyle {
    let size: CGFloat
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, size: size) }
    private struct Styled: View {
        @Environment(\.isFocused) private var focused
        let configuration: Configuration
        let size: CGFloat
        var body: some View {
            configuration.label
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(focused ? .black : .white)
                .frame(width: size, height: size)
                .background { Circle().fill(focused ? AnyShapeStyle(.white) : AnyShapeStyle(.ultraThinMaterial)) }
                .scaleEffect(configuration.isPressed ? 0.94 : focused ? 1.1 : 1)
                .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 12, y: 6)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

/// Subtitles and the Episodes / Info tabs: a small glass pill, white when focused.
private struct PillStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, selected: selected) }
    private struct Styled: View {
        @Environment(\.isFocused) private var focused
        let configuration: Configuration
        let selected: Bool
        var body: some View {
            configuration.label
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 18).padding(.vertical, 8)
                .foregroundStyle(focused ? .black : selected ? .white : .white.opacity(0.8))
                .background {
                    Capsule().fill(focused ? AnyShapeStyle(.white) : selected ? AnyShapeStyle(.white.opacity(0.25)) : AnyShapeStyle(.ultraThinMaterial))
                }
                .scaleEffect(configuration.isPressed ? 0.96 : focused ? 1.06 : 1)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

/// Episodes / Info: plain text tabs like Apple's player; a soft capsule when focused or open.
private struct TabStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, selected: selected) }
    private struct Styled: View {
        @Environment(\.isFocused) private var focused
        let configuration: Configuration
        let selected: Bool
        var body: some View {
            configuration.label
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 6)
                .foregroundStyle(focused ? .black : selected ? .white : .white.opacity(0.6))
                .background {
                    Capsule().fill(focused ? AnyShapeStyle(.white) : selected ? AnyShapeStyle(.white.opacity(0.2)) : AnyShapeStyle(.clear))
                }
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

/// Netflix-style overlay buttons (Skip Intro, Watch Credits, Next Episode): dark with a thin white border;
/// white with black text when focused or when a click on the remote will press it ("armed").
/// fill: Next Episode's countdown, a band that grows across the button.
private struct NetflixStyle: ButtonStyle {
    let armed: Bool
    var fill: Double? = nil
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, armed: armed, fill: fill) }
    private struct Styled: View {
        @Environment(\.isFocused) private var focused
        let configuration: Configuration
        let armed: Bool
        let fill: Double?
        var body: some View {
            let lit = focused || armed
            configuration.label
                .font(.callout.weight(.bold))
                .padding(.horizontal, 30).padding(.vertical, 16)
                .foregroundStyle(lit ? .black : .white)
                .background {
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 6).fill(lit ? AnyShapeStyle(.white) : AnyShapeStyle(.black.opacity(0.55)))
                        if let fill {
                            GeometryReader { g in
                                Rectangle().fill(lit ? Color.black.opacity(0.14) : Color.white.opacity(0.22))
                                    .frame(width: g.size.width * min(1, max(0, fill)))
                                    .animation(.linear(duration: 1), value: fill)
                            }
                            .clipShape(.rect(cornerRadius: 6))
                        }
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(lit ? 0 : 0.8), lineWidth: 2))
                .scaleEffect(configuration.isPressed ? 0.97 : focused ? 1.05 : 1)
                .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

/// The progress line with times; a knob when focused, yellow while scrubbing.
private struct ProgressControl: View {
    let engine: any PlayerEngine
    let scrubTarget: Double?
    let focused: Bool

    var body: some View {
        let shown = scrubTarget ?? engine.currentTime
        let total = max(engine.duration, 1)
        VStack(spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(.white).frame(width: g.size.width * min(1, max(0, engine.currentTime / total)))
                    if focused || scrubTarget != nil {
                        Circle().fill(scrubTarget != nil ? Color.yellow : .white).frame(width: 18, height: 18)
                            .offset(x: g.size.width * min(1, max(0, shown / total)) - 9)
                    }
                }
            }
            .frame(height: focused ? 8 : 5)
            HStack {
                Text(formatTime(shown)).monospacedDigit()
                if engine.status == .buffering { ProgressView().scaleEffect(0.6) }
                Spacer()
                Text("-" + formatTime(max(0, engine.duration - shown))).monospacedDigit()
            }
            .font(.caption2)
            .foregroundStyle(focused ? .white : .white.opacity(0.75))
        }
        .padding(.vertical, 6)
        .animation(.easeOut(duration: 0.15), value: focused)
    }
}

/// Subtitles & Audio: a small box at the bottom right, over the Subtitles button (not a full-screen sheet).
/// The first button is a one-press subtitles toggle (Kodi carry-over P2); long track lists scroll inside the box.
private struct InfoPanel: View {
    let engine: any PlayerEngine
    let close: () -> Void
    @FocusState private var toggleFocused: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if engine.subtitleTracks.isEmpty {
                Label("This file has no subtitles", systemImage: "captions.bubble").font(.caption2).foregroundStyle(.secondary)
            } else {
                Button(action: toggleSubtitles) {
                    Label(engine.selectedSubtitleID == nil ? "Turn Subtitles On" : "Turn Subtitles Off",
                          systemImage: engine.selectedSubtitleID == nil ? "captions.bubble" : "captions.bubble.fill")
                }
                .buttonStyle(PillStyle(selected: false))
                .focused($toggleFocused, equals: true)
            }
            HStack(alignment: .top, spacing: 24) {
                column("Subtitles", rows: engine.subtitleTracks.count + 1) {
                    // With no toggle button (no subtitles), focus starts here so Back and the remote still work.
                    row("Off", engine.selectedSubtitleID == nil) { engine.selectSubtitle(id: nil) }
                        .focused($toggleFocused, equals: engine.subtitleTracks.isEmpty)
                    ForEach(engine.subtitleTracks) { t in row(t.title, engine.selectedSubtitleID == t.id) { engine.selectSubtitle(id: t.id) } }
                }
                column("Audio", rows: max(1, engine.audioTracks.count)) {
                    ForEach(engine.audioTracks) { t in row(t.title, engine.selectedAudioID == t.id) { engine.selectAudio(id: t.id) } }
                }
            }
        }
        .padding(24)
        .frame(width: 720, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
        .onAppear { toggleFocused = true }
        .defaultFocus($toggleFocused, true)
        .tvExitCommand(perform: close)
    }

    /// English when turning on (P1), else the first track.
    private func toggleSubtitles() {
        if engine.selectedSubtitleID != nil { engine.selectSubtitle(id: nil); return }
        let english = engine.subtitleTracks.first { ($0.language ?? "").hasPrefix("en") && !$0.title.contains("Forced") }
        if let t = english ?? engine.subtitleTracks.first { engine.selectSubtitle(id: t.id) }
    }

    private func column(_ title: String, rows: Int, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption2.bold()).foregroundStyle(.secondary).padding(.leading, 12)
            // Short lists take only their own height; long ones scroll inside the box (6 lines show).
            ScrollView { VStack(alignment: .leading, spacing: 2) { content() }.padding(.vertical, 4) }
                .frame(height: CGFloat(min(rows, 6)) * 44 + 8)
        }
        .frame(width: 324, alignment: .leading)
        .tvFocusSection()
    }

    private func row(_ title: String, _ selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").font(.caption2.bold()).opacity(selected ? 1 : 0)
                Text(title).lineLimit(1)
            }
        }
        .buttonStyle(MenuRowStyle())
    }
}

/// A compact menu line: white with black text when focused.
private struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }
    private struct Styled: View {
        @Environment(\.isFocused) private var focused
        let configuration: Configuration
        var body: some View {
            configuration.label
                .font(.caption2)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(focused ? .black : .white)
                .background(RoundedRectangle(cornerRadius: 10).fill(focused ? Color.white : Color.clear))
                .animation(.easeOut(duration: 0.12), value: focused)
        }
    }
}

/// Press-and-hold of the clickpad's left, right or centre, from recognizers on the window (like ScrubGesture).
/// A hold that `canHold` turns down never begins, so the press stays an ordinary click.
private struct HoldPresses: UIViewRepresentable {
    let canHold: (UIPress.PressType) -> Bool
    let onHold: (UIPress.PressType) -> Void
    let onRelease: (UIPress.PressType) -> Void

    /// The recognizers' delegate (UIView has its own gestureRecognizerShouldBegin, so not the view itself).
    final class Gate: NSObject, UIGestureRecognizerDelegate {
        var canHold: ((UIPress.PressType) -> Bool)?
        func gestureRecognizerShouldBegin(_ r: UIGestureRecognizer) -> Bool {
            guard let t = HookView.type(of: r) else { return false }
            return canHold?(t) ?? false
        }
        /// The focused button reads the centre press with its own recognizer; a hold has to run alongside it.
        func gestureRecognizer(_ r: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    final class HookView: UIView {
        let gate = Gate()
        var recognizers: [UILongPressGestureRecognizer] = []
        var onHold: ((UIPress.PressType) -> Void)?
        var onRelease: ((UIPress.PressType) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizers.forEach { $0.view?.removeGestureRecognizer($0) }
            recognizers = []
            guard let window else { return }
            for type in [UIPress.PressType.leftArrow, .rightArrow, .select] {
                let r = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
                r.allowedPressTypes = [NSNumber(value: type.rawValue)]
                r.allowedTouchTypes = []                  // clicks only: a resting thumb on the touch surface isn't a hold
                r.minimumPressDuration = 0.5
                r.delegate = gate
                window.addGestureRecognizer(r)
                recognizers.append(r)
            }
        }
        static func type(of r: UIGestureRecognizer) -> UIPress.PressType? {
            (r.allowedPressTypes.first?.intValue).flatMap(UIPress.PressType.init(rawValue:))
        }
        @objc func held(_ r: UILongPressGestureRecognizer) {
            guard let t = Self.type(of: r) else { return }
            switch r.state {
            case .began: onHold?(t)
            case .ended, .cancelled, .failed: onRelease?(t)
            default: break
            }
        }
        deinit { let rs = recognizers; MainActor.assumeIsolated { rs.forEach { $0.view?.removeGestureRecognizer($0) } } }
    }

    func makeUIView(context: Context) -> HookView { let v = HookView(); update(v); return v }
    func updateUIView(_ v: HookView, context: Context) { update(v) }
    private func update(_ v: HookView) { v.gate.canHold = canHold; v.onHold = onHold; v.onRelease = onRelease }
    static func dismantleUIView(_ v: HookView, coordinator: ()) {
        v.recognizers.forEach { $0.view?.removeGestureRecognizer($0) }
        v.recognizers = []
    }
}

/// Touch-surface pan, read from a recognizer on the window (indirect touches go to the focused view's window).
private struct ScrubGesture: UIViewRepresentable {
    let onPan: (CGFloat) -> Void

    final class HookView: UIView {
        var recognizer: UIPanGestureRecognizer?
        var onPan: ((CGFloat) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let r = recognizer { r.view?.removeGestureRecognizer(r) }
            guard let window else { return }
            let r = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            r.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            r.cancelsTouchesInView = false
            window.addGestureRecognizer(r)
            recognizer = r
        }
        @objc func pan(_ r: UIPanGestureRecognizer) {
            if r.state == .changed { onPan?(r.translation(in: self).x) }
        }
        deinit { if let r = recognizer { MainActor.assumeIsolated { r.view?.removeGestureRecognizer(r) } } }
    }

    func makeUIView(context: Context) -> HookView { let v = HookView(); v.onPan = onPan; return v }
    func updateUIView(_ v: HookView, context: Context) { v.onPan = onPan }
    static func dismantleUIView(_ v: HookView, coordinator: ()) {
        if let r = v.recognizer { r.view?.removeGestureRecognizer(r); v.recognizer = nil }
    }
}
#endif
