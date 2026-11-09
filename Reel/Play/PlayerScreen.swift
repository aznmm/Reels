import SwiftUI
import UIKit
import ReelCore
import ReelPlayerKit

/// The player: click shows the transport bar (or skips intro/recap when that card is up), left/right ±10 s,
/// down opens Subtitles & Audio, touch pan scrubs while the bar is up, Back closes the panel then exits.
struct PlayerScreen: View {
    let engine: any PlayerEngine
    let controller: PlayFlowController
    let title: String
    /// P5: the next episode (nil for movies and the last episode).
    var next: PlayRequest? = nil
    var onPlayNext: () -> Void = {}
    let onExit: () -> Void
    @State private var playNextDismissed = false
    @State private var countdown = 10
    @State private var showBar = false
    @State private var showPanel = false
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubTarget: Double?
    @State private var scrubBase: Double = 0
    @FocusState private var surfaceFocused: Bool

    var body: some View {
        ZStack {
            engine.makeView()
            Button(action: selectPressed) { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity) }
                .buttonStyle(InvisibleButtonStyle())
                .focused($surfaceFocused)
                .disabled(showPanel)
                .onMoveCommand(perform: move)
                .onPlayPauseCommand(perform: togglePlay)
                .onExitCommand(perform: backPressed)
            if engine.status == .paused && !showPanel {
                Image(systemName: "pause.fill").font(.system(size: 90)).foregroundStyle(.white.opacity(0.9))
                    .padding(50).background(.black.opacity(0.35), in: Circle()).transition(.opacity)
            }
            if showBar || scrubTarget != nil || (engine.status == .paused && !showPanel) {
                TransportBar(engine: engine, title: title, scrubTarget: scrubTarget)
                    .frame(maxHeight: .infinity, alignment: .bottom).transition(.opacity)
            }
            if showingPlayNext, let next {
                PlayNextCard(next: next, countdown: countdown)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 90).padding(.bottom, showBar ? 220 : 90)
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
                        controller.log.info("Play Next: countdown finished")
                        onPlayNext()
                    }
            } else if let prompt = controller.skipPrompt, !showPanel {
                SkipCard(label: prompt.label).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 90).padding(.bottom, showBar ? 220 : 90)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if showPanel {
                InfoPanel(engine: engine) { withAnimation { showPanel = false }; surfaceFocused = true }
                    .frame(maxHeight: .infinity, alignment: .top).transition(.move(edge: .top))
            }
            ScrubGesture { dx in
                guard showBar || scrubTarget != nil, engine.duration > 0 else { return }
                if scrubTarget == nil { scrubBase = engine.currentTime }
                scrubTarget = min(max(0, scrubBase + dx / 1920 * engine.duration * 0.3), engine.duration - 1)
                keepBarVisible()
            }
            .allowsHitTesting(false)
        }
        .animation(.easeInOut(duration: 0.25), value: controller.skipPrompt)
        .animation(.easeInOut(duration: 0.3), value: showingPlayNext)
        .animation(.easeInOut(duration: 0.25), value: showBar)
        .onAppear { surfaceFocused = true }
        .onChange(of: engine.status) { _, status in
            controller.engineStatusChanged()
            // Don't leave a black screen when the file ends (stage 4 adds Play Next for episodes).
            if status == .ended {
                if next != nil && !playNextDismissed { controller.log.info("Play Next: episode ended"); onPlayNext(); return }
                Task { try? await Task.sleep(for: .seconds(1.5)); onExit() }
            }
        }
    }

    private func selectPressed() {
        if showingPlayNext {
            onPlayNext()
        } else if let target = scrubTarget {
            scrubTarget = nil
            Task { await engine.seek(to: target) }
            keepBarVisible()
        } else if controller.skipPrompt != nil {
            Task { await controller.skip() }
        } else if engine.status == .paused {
            togglePlay()                       // like Apple's player: a click resumes a paused video
        } else {
            showBar.toggle()
            if showBar { keepBarVisible() }
        }
    }

    private func move(_ direction: MoveCommandDirection) {
        switch direction {
        case .left, .right:
            guard scrubTarget == nil else { return }
            let delta: Double = direction == .left ? -10 : 10
            Task { await engine.seek(to: max(0, engine.currentTime + delta)) }
            keepBarVisible()
        case .down:
            surfaceFocused = false               // hand focus to the panel
            withAnimation { showPanel = true; showBar = false }
        case .up:
            showBar = false; scrubTarget = nil
        @unknown default: break
        }
    }

    private var showingPlayNext: Bool {
        next != nil && !playNextDismissed && !showPanel && scrubTarget == nil && controller.creditsReached
    }

    /// Back hides the bar or cancels a scrub first, so one press never quits a movie by accident.
    private func backPressed() {
        if scrubTarget != nil { scrubTarget = nil; return }
        if showingPlayNext { playNextDismissed = true; return }   // keep watching the credits
        if showBar && engine.status == .playing { showBar = false; return }
        onExit()
    }

    private func togglePlay() {
        if engine.status == .playing {
            engine.pause(); Task { await controller.userPaused() }
        } else {
            engine.play(); Task { await controller.userResumed() }
        }
        keepBarVisible()
    }

    private func keepBarVisible() {
        showBar = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, scrubTarget == nil, engine.status == .playing else { return }
            showBar = false
        }
    }
}

struct InvisibleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

private struct TransportBar: View {
    let engine: any PlayerEngine
    let title: String
    let scrubTarget: Double?

    var body: some View {
        let shown = scrubTarget ?? engine.currentTime
        let fraction = engine.duration > 0 ? shown / engine.duration : 0
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Label(engine.subtitleTracks.isEmpty ? "No Subtitles" : engine.selectedSubtitleID == nil ? "Subtitles Off" : "Subtitles On",
                      systemImage: engine.selectedSubtitleID == nil ? "captions.bubble" : "captions.bubble.fill")
                    .font(.caption)
                Text("▼ Subtitles & Audio").font(.caption).foregroundStyle(.secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(.white).frame(width: g.size.width * min(1, max(0, engine.currentTime / max(engine.duration, 1))))
                    if scrubTarget != nil {
                        Rectangle().fill(.yellow).frame(width: 4, height: 24).offset(x: g.size.width * fraction - 2)
                    }
                }
            }
            .frame(height: 10)
            HStack {
                Text(formatTime(shown)).monospacedDigit()
                if engine.status == .paused { Image(systemName: "pause.fill") }
                if engine.status == .buffering { ProgressView().scaleEffect(0.6) }
                Spacer()
                Text("-" + formatTime(max(0, engine.duration - shown))).monospacedDigit()
            }
            .font(.caption)
        }
        .padding(.horizontal, 90).padding(.vertical, 50)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
    }
}

/// Kodi carry-over P5: bottom-right card at the credits; counts down into the next episode.
private struct PlayNextCard: View {
    let next: PlayRequest
    let countdown: Int
    var body: some View {
        HStack(spacing: 24) {
            ZStack {
                Circle().stroke(.white.opacity(0.25), lineWidth: 6)
                Circle().trim(from: 0, to: CGFloat(countdown) / 10).stroke(.white, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90)).animation(.linear(duration: 1), value: countdown)
                Text("\(countdown)").font(.title3.bold()).monospacedDigit()
            }
            .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 6) {
                Text("Up Next").font(.caption).foregroundStyle(.secondary)
                Text(next.title).font(.headline).lineLimit(1)
                if let s = next.subtitle { Text(s).font(.callout).lineLimit(1) }
                Text("Press to play now · Back to keep watching").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 24)
        .frame(maxWidth: 760, alignment: .leading)
        .background(.thinMaterial, in: .rect(cornerRadius: 18))
    }
}

/// Kodi carry-over P4: bottom-right card; a click on the remote skips.
private struct SkipCard: View {
    let label: String
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "forward.end.fill")
            Text(label).font(.headline)
        }
        .padding(.horizontal, 36).padding(.vertical, 22)
        .background(.thinMaterial, in: .rect(cornerRadius: 16))
        .overlay(alignment: .bottom) { Text("Press to skip").font(.caption2).foregroundStyle(.secondary).offset(y: 30) }
    }
}

/// Swipe down: Subtitles & Audio. The first button is a one-press subtitles toggle (Kodi carry-over P2).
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
