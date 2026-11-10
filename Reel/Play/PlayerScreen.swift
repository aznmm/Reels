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

    var body: some View {
        ZStack {
            engine.makeView()
            Button(action: surfaceClicked) { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity) }
                .buttonStyle(InvisibleButtonStyle())
                .focused($surfaceFocused)
                .disabled(mode != .hidden || showingPlayNext)
                .onMoveCommand(perform: surfaceMoved)
                .accessibilityLabel("Video")
            if engine.status == .paused && mode == .hidden {
                Image(systemName: "pause.fill").font(.system(size: 90)).foregroundStyle(.white.opacity(0.9))
                    .padding(50).background(.black.opacity(0.35), in: Circle()).transition(.opacity)
            }
            if mode == .hidden && (flashBar || engine.status == .paused) {
                passiveBar.frame(maxHeight: .infinity, alignment: .bottom).transition(.opacity).allowsHitTesting(false)
            }
            if mode == .controls || mode == .more {
                controls.frame(maxHeight: .infinity, alignment: .bottom).transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if mode == .hidden || mode == .controls { cards }
            if mode == .subtitles {
                InfoPanel(engine: engine, close: closeSubtitles)
                    .frame(maxHeight: .infinity, alignment: .top).transition(.move(edge: .top))
            }
            ScrubGesture { dx in
                guard mode == .controls, focus == .bar, engine.duration > 0, abs(dx) > 30 || scrubTarget != nil else { return }
                if scrubTarget == nil { scrubBase = engine.currentTime }
                scrubTarget = min(max(0, scrubBase + dx / 1920 * engine.duration * 0.3), engine.duration - 1)
                keepControlsUp()
            }
            .allowsHitTesting(false)
        }
        .onPlayPauseCommand(perform: togglePlay)
        .onExitCommand(perform: backPressed)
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
        VStack(alignment: .leading, spacing: 16) {
            Text(request.title).font(.headline)
            ProgressControl(engine: engine, scrubTarget: nil, focused: false)
        }
        .padding(.horizontal, 90).padding(.top, 60).padding(.bottom, 50)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
    }

    /// Apple TV-style: title top-left, a thin progress line, small glass buttons. Transport centred, Subtitles right.
    private var controls: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(more.heading.isEmpty ? request.title : more.heading).font(.headline).lineLimit(1)
                if !more.subheading.isEmpty { Text(more.subheading).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
            }
            Button(action: barClicked) { ProgressControl(engine: engine, scrubTarget: scrubTarget, focused: focus == .bar) }
                .buttonStyle(InvisibleButtonStyle())
                .focused($focus, equals: .bar)
                .onMoveCommand { d in if (d == .left || d == .right) && scrubTarget == nil { seek(d == .left ? -10 : 10) } }
                .accessibilityLabel("Progress")
            ZStack {
                HStack(spacing: 26) {
                    round("gobackward.10", "Back 10 seconds", .back10, size: 58) { seek(-10) }
                    round(engine.status == .paused ? "play.fill" : "pause.fill", engine.status == .paused ? "Play" : "Pause", .playPause, size: 70) { togglePlay() }
                    round("goforward.10", "Forward 10 seconds", .forward10, size: 58) { seek(10) }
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
            .focusSection()
            HStack(spacing: 12) {
                if more.show != nil { tabButton("Episodes", .episodes) }
                tabButton("Info", .info)
            }
            .focusSection()
            .defaultFocus($focus, more.show != nil ? .tab(.episodes) : .tab(.info), priority: .userInitiated)
            if mode == .more {
                Group {
                    if tab == .episodes && more.show != nil { episodesRow } else { infoView }
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 90).padding(.top, 70).padding(.bottom, 36)
        .background(LinearGradient(colors: mode == .more ? [.black.opacity(0.3), .black.opacity(0.85), .black.opacity(0.95)]
                                                         : [.clear, .black.opacity(0.55), .black.opacity(0.85)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    /// Kodi carry-over P4/P5, Netflix-style. Skip Intro / Recap: one button bottom-right; with nothing else on screen a click presses it,
    /// so it shows white. Up Next at the credits: Watch Credits and Next Episode (filling up as it counts down);
    /// it takes the focus, Back or Watch Credits keeps watching.
    @ViewBuilder private var cards: some View {
        let bottom: CGFloat = mode == .controls ? 300 : 80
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
                .onMoveCommand { d in if d == .up && mode == .hidden { showControls() } }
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
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(more.episodes) { e in
                        let current = EpisodeKey(season: e.season, episode: e.number) == more.current
                        VStack(alignment: .leading, spacing: 12) {
                            Button { playEpisode(e) } label: {
                                RemoteImage(path: e.stillPath, size: .medium)
                                    .frame(width: 384, height: 216)
                                    .overlay(alignment: .topLeading) {
                                        if current {
                                            Text("Now Playing").font(.caption2.bold())
                                                .padding(.horizontal, 12).padding(.vertical, 6)
                                                .background(.black.opacity(0.75), in: Capsule()).padding(12)
                                        }
                                    }
                            }
                            .buttonStyle(.card)
                            .focused($focus, equals: .episode(e.number))
                            .accessibilityLabel("E\(e.number) · \(e.title)")
                            Text("E\(e.number) · \(e.title)").font(.caption).lineLimit(1).frame(width: 384, alignment: .leading)
                        }
                        .id(e.number)
                    }
                }
                .padding(.vertical, 24)
            }
            .scrollClipDisabled()
            .onAppear { if let c = more.current { proxy.scrollTo(c.episode, anchor: .leading) } }
        }
        .focusSection()
        .defaultFocus($focus, more.current.map { .episode($0.episode) }, priority: .userInitiated)
    }

    private var infoView: some View {
        HStack(alignment: .top, spacing: 70) {
            Text(more.overview.isEmpty ? "No description." : more.overview)
                .font(.callout).lineLimit(6).frame(maxWidth: 1000, alignment: .leading)
            LazyVGrid(columns: [GridItem(.fixed(330), spacing: 40, alignment: .topLeading), GridItem(.fixed(330), alignment: .topLeading)],
                      alignment: .leading, spacing: 18) {
                ForEach(more.facts, id: \.label) { f in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.label).font(.caption2.bold()).foregroundStyle(.secondary)
                        Text(f.value).font(.caption).lineLimit(2)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 10)
        .frame(height: 250, alignment: .top)
    }

    private func round(_ icon: String, _ label: String, _ id: Control, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon) }
            .buttonStyle(RoundStyle(size: size))
            .focused($focus, equals: id)
            .accessibilityLabel(label)
    }

    private func tabButton(_ title: String, _ t: MoreTab) -> some View {
        Button(title) { if t == .episodes, let c = more.current { focus = .episode(c.episode) } }
            .buttonStyle(PillStyle(selected: mode == .more && tab == t))
            .focused($focus, equals: .tab(t))
    }

    // MARK: remote

    private func surfaceClicked() {
        if showingPlayNext {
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
        switch direction {
        case .left, .right: seek(direction == .left ? -10 : 10); flash()
        case .up, .down: showControls()
        @unknown default: break
        }
    }

    private func barClicked() {
        if let target = scrubTarget {
            scrubTarget = nil
            Task { await engine.seek(to: target) }
        } else {
            togglePlay()
        }
        keepControlsUp()
    }

    /// Back steps out one level: Episodes/Info → controls → video → exit. Never quits a video by accident.
    private func backPressed() {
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
        if engine.status == .playing {
            engine.pause(); Task { await controller.userPaused() }
        } else {
            engine.play(); Task { await controller.userResumed() }
        }
        keepControlsUp()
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
                .font(.system(size: size * 0.36, weight: .semibold))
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
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 22).padding(.vertical, 10)
                .foregroundStyle(focused ? .black : selected ? .white : .white.opacity(0.8))
                .background {
                    Capsule().fill(focused ? AnyShapeStyle(.white) : selected ? AnyShapeStyle(.white.opacity(0.25)) : AnyShapeStyle(.ultraThinMaterial))
                }
                .scaleEffect(configuration.isPressed ? 0.96 : focused ? 1.06 : 1)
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
        VStack(spacing: 14) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(.white).frame(width: g.size.width * min(1, max(0, engine.currentTime / total)))
                    if focused || scrubTarget != nil {
                        Circle().fill(scrubTarget != nil ? Color.yellow : .white).frame(width: 22, height: 22)
                            .offset(x: g.size.width * min(1, max(0, shown / total)) - 11)
                    }
                }
            }
            .frame(height: focused ? 10 : 6)
            HStack {
                Text(formatTime(shown)).monospacedDigit()
                if engine.status == .buffering { ProgressView().scaleEffect(0.6) }
                Spacer()
                Text("-" + formatTime(max(0, engine.duration - shown))).monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(focused ? .white : .white.opacity(0.8))
        }
        .padding(.vertical, 10)
        .animation(.easeOut(duration: 0.15), value: focused)
    }
}

/// Subtitles & Audio, from the button at the bottom right of the controls. The first button is a one-press subtitles toggle (Kodi carry-over P2).
private struct InfoPanel: View {
    let engine: any PlayerEngine
    let close: () -> Void
    @FocusState private var toggleFocused: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            if engine.subtitleTracks.isEmpty {
                Label("This file has no subtitles", systemImage: "captions.bubble").foregroundStyle(.secondary)
            } else {
                Button(action: toggleSubtitles) {
                    Label(engine.selectedSubtitleID == nil ? "Turn Subtitles On" : "Turn Subtitles Off",
                          systemImage: engine.selectedSubtitleID == nil ? "captions.bubble" : "captions.bubble.fill")
                }
                .focused($toggleFocused, equals: true)
            }
            HStack(alignment: .top, spacing: 80) {
                column("Subtitles") {
                    // With no toggle button (no subtitles), focus starts here so Back and the remote still work.
                    row("Off", engine.selectedSubtitleID == nil) { engine.selectSubtitle(id: nil) }
                        .focused($toggleFocused, equals: engine.subtitleTracks.isEmpty)
                    ForEach(engine.subtitleTracks) { t in row(t.title, engine.selectedSubtitleID == t.id) { engine.selectSubtitle(id: t.id) } }
                }
                column("Audio") {
                    ForEach(engine.audioTracks) { t in row(t.title, engine.selectedAudioID == t.id) { engine.selectAudio(id: t.id) } }
                }
            }
        }
        .padding(.horizontal, 90).padding(.vertical, 50)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial)
        .onAppear { toggleFocused = true }
        .defaultFocus($toggleFocused, true)
        .onExitCommand(perform: close)
    }

    /// English when turning on (P1), else the first track.
    private func toggleSubtitles() {
        if engine.selectedSubtitleID != nil { engine.selectSubtitle(id: nil); return }
        let english = engine.subtitleTracks.first { ($0.language ?? "").hasPrefix("en") && !$0.title.contains("Forced") }
        if let t = english ?? engine.subtitleTracks.first { engine.selectSubtitle(id: t.id) }
    }

    private func column(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(.secondary)
            ScrollView { VStack(alignment: .leading, spacing: 4) { content() } }.frame(maxHeight: 420).scrollClipDisabled()
        }
    }

    private func row(_ title: String, _ selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { Image(systemName: "checkmark").opacity(selected ? 1 : 0); Text(title).lineLimit(1) }
        }
        .buttonStyle(.plain)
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
