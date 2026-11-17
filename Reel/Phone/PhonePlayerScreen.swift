#if os(iOS)
import SwiftUI
import UIKit
import ReelCore
import ReelPlayerKit

/// The iPhone player, landscape. Tap shows or hides the controls: X and the title at the top, −10 / play-pause / +10
/// in the middle, a scrubber with times and Subtitles & Audio at the bottom. Netflix-style Skip and Up Next bottom right.
/// Swipe down or X exits.
struct PhonePlayerScreen: View {
    @Environment(AppEnvironment.self) private var env
    let engine: any PlayerEngine
    let controller: PlayFlowController
    let request: PlayRequest
    var next: PlayRequest? = nil
    var onPlayNext: () -> Void = {}
    var onPlay: (PlayRequest) -> Void = { _ in }
    let onExit: () -> Void

    @State private var controlsUp = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrub: Double?
    @State private var showTracks = false
    @State private var playNextDismissed = false
    @State private var countdown = 10

    var body: some View {
        // The picture fills the whole screen, behind the Dynamic Island too; the controls stay inside the safe area.
        ZStack {
            Color.black
            engine.makeView()
            Color.clear.contentShape(Rectangle())
                .onTapGesture { controlsUp ? hide() : show() }
                .gesture(DragGesture(minimumDistance: 40).onEnded { v in if v.translation.height > 120 { onExit() } })
                .accessibilityLabel("Video")
        }
        .ignoresSafeArea()
        .overlay {
            ZStack {
                if controlsUp { controls.transition(.opacity) }
                cards
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .animation(.easeInOut(duration: 0.2), value: controlsUp)
        .animation(.easeInOut(duration: 0.25), value: controller.skipPrompt)
        .animation(.easeInOut(duration: 0.3), value: showingPlayNext)
        .sheet(isPresented: $showTracks) { PhoneTracksSheet(engine: engine).presentationDetents([.medium]) }
        .onAppear { setLandscape(true); keepUp() }
        .onDisappear { setLandscape(false) }
        .onChange(of: engine.status) { _, status in
            controller.engineStatusChanged()
            if status == .playing { keepUp() }
            if status == .ended {
                if next != nil && !playNextDismissed { controller.log.info("Play Next: episode ended"); onPlayNext(); return }
                Task { try? await Task.sleep(for: .seconds(1.5)); onExit() }
            }
        }
    }

    // MARK: controls

    private var controls: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.6), .clear, .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
            VStack {
                HStack(spacing: 14) {
                    Button(action: onExit) { Image(systemName: "xmark").font(.headline).frame(width: 40, height: 40) }
                        .background(.ultraThinMaterial, in: Circle())
                        .accessibilityLabel("Close")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(request.title).font(.headline).lineLimit(1)
                        if let s = request.subtitle { Text(s).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
                    }
                    Spacer()
                }
                Spacer()
                HStack(spacing: 44) {
                    round("gobackward.10", "Back 10 seconds", 24) { seek(-10) }
                    round(engine.status == .paused ? "play.fill" : "pause.fill", engine.status == .paused ? "Play" : "Pause", 34) { togglePlay() }
                    round("goforward.10", "Forward 10 seconds", 24) { seek(10) }
                }
                Spacer()
                VStack(spacing: 6) {
                    Slider(value: Binding(get: { scrub ?? engine.currentTime }, set: { scrub = $0; keepUp() }),
                           in: 0...max(engine.duration, 1)) { editing in
                        if !editing, let t = scrub { scrub = nil; Task { await engine.seek(to: t) } }
                    }
                    .tint(.white)
                    .accessibilityLabel("Progress")
                    HStack {
                        Text(formatTime(scrub ?? engine.currentTime)).monospacedDigit()
                        if engine.status == .buffering { ProgressView().controlSize(.small) }
                        Spacer()
                        Button { showTracks = true; hideTask?.cancel() } label: {
                            Label(engine.subtitleTracks.isEmpty ? "Audio" : engine.selectedSubtitleID == nil ? "Subtitles Off" : "Subtitles On",
                                  systemImage: engine.selectedSubtitleID == nil ? "captions.bubble" : "captions.bubble.fill")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        Text("-" + formatTime(max(0, engine.duration - (scrub ?? engine.currentTime)))).monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
        .foregroundStyle(.white)
    }

    private func round(_ icon: String, _ label: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: size, weight: .semibold)).frame(width: size * 2, height: size * 2) }
            .background(.ultraThinMaterial.opacity(0.6), in: Circle())
            .accessibilityLabel(label)
    }

    /// Netflix-style: Skip Intro / Recap bottom right; Up Next at the credits with Watch Credits and a Next Episode
    /// button that fills as it counts down (paused credits hold the count).
    @ViewBuilder private var cards: some View {
        if showingPlayNext, let next {
            VStack(alignment: .trailing, spacing: 10) {
                Text(upNextLine(next)).font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(1).shadow(radius: 4)
                HStack(spacing: 12) {
                    Button("Watch Credits") { controller.log.info("Play Next: watching the credits"); playNextDismissed = true }
                        .buttonStyle(PhoneNetflixStyle())
                    Button(action: onPlayNext) { Label("Next Episode", systemImage: "play.fill") }
                        .buttonStyle(PhoneNetflixStyle(filled: true, fill: Double(10 - countdown) / 10))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 24).padding(.bottom, controlsUp ? 96 : 28)
            .transition(.move(edge: .trailing).combined(with: .opacity))
            .task {
                controller.log.info("Play Next card at \(Int(engine.currentTime))/\(Int(engine.duration)) s")
                var i = 10
                while i > 0 {
                    countdown = i
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { return }
                    if engine.status != .paused { i -= 1 }
                }
                countdown = 0
                controller.log.info("Play Next: countdown finished")
                onPlayNext()
            }
        } else if let prompt = controller.skipPrompt {
            Button {
                controller.log.info("skip pressed at \(Int(engine.currentTime)) s")
                Task { await controller.skip() }
            } label: { Label(prompt.label, systemImage: "forward.end.fill") }
                .buttonStyle(PhoneNetflixStyle(filled: true))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 24).padding(.bottom, controlsUp ? 96 : 28)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    private var showingPlayNext: Bool { next != nil && !playNextDismissed && scrub == nil && controller.creditsReached }

    private func upNextLine(_ next: PlayRequest) -> String {
        var parts = ["Up Next"]
        if case let .episode(_, _, s, e) = next.media { parts.append("S\(s) E\(e)") }
        if let t = next.subtitle { parts.append(t) }
        return parts.joined(separator: " · ")
    }

    // MARK: actions

    private func seek(_ delta: Double) {
        Task { await engine.seek(to: min(max(0, engine.currentTime + delta), max(0, engine.duration - 1))) }
        keepUp()
    }

    private func togglePlay() {
        if engine.status == .playing { engine.pause(); Task { await controller.userPaused() } }
        else { engine.play(); Task { await controller.userResumed() } }
        keepUp()
    }

    private func show() { controlsUp = true; keepUp() }
    private func hide() { hideTask?.cancel(); controlsUp = false }

    /// The controls hide after 4 s without a touch while the video plays.
    private func keepUp() {
        hideTask?.cancel()
        guard controlsUp else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, scrub == nil, !showTracks, engine.status == .playing else { return }
            controlsUp = false
        }
    }

    /// The app is portrait; the player turns it landscape while it's up.
    private func setLandscape(_ on: Bool) {
        let log = env.log
        PhoneAppDelegate.orientations = on ? .landscape : .portrait
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { log.info("rotate: no window scene"); return }
        var vc = scene.keyWindow?.rootViewController
        while let v = vc { v.setNeedsUpdateOfSupportedInterfaceOrientations(); vc = v.presentedViewController }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: on ? .landscape : .portrait)) { error in
            log.info("rotate \(on ? "landscape" : "portrait") failed: \(error.localizedDescription)")
        }
    }
}

/// Lets the player turn the app landscape (everything else stays portrait).
final class PhoneAppDelegate: NSObject, UIApplicationDelegate {
    static var orientations: UIInterfaceOrientationMask = .portrait
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientations
    }
}

/// Subtitles & Audio as a half-height sheet: a one-tap subtitles toggle (P2), then the tracks.
private struct PhoneTracksSheet: View {
    let engine: any PlayerEngine
    var body: some View {
        NavigationStack {
            List {
                if !engine.subtitleTracks.isEmpty {
                    Button(engine.selectedSubtitleID == nil ? "Turn Subtitles On" : "Turn Subtitles Off") {
                        if engine.selectedSubtitleID != nil { engine.selectSubtitle(id: nil); return }
                        let english = engine.subtitleTracks.first { ($0.language ?? "").hasPrefix("en") && !$0.title.contains("Forced") }
                        if let t = english ?? engine.subtitleTracks.first { engine.selectSubtitle(id: t.id) }
                    }
                }
                Section("Subtitles") {
                    row("Off", engine.selectedSubtitleID == nil) { engine.selectSubtitle(id: nil) }
                    ForEach(engine.subtitleTracks) { t in row(t.title, engine.selectedSubtitleID == t.id) { engine.selectSubtitle(id: t.id) } }
                }
                Section("Audio") {
                    ForEach(engine.audioTracks) { t in row(t.title, engine.selectedAudioID == t.id) { engine.selectAudio(id: t.id) } }
                }
            }
            .navigationTitle("Subtitles & Audio")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func row(_ title: String, _ selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { Text(title); Spacer(); if selected { Image(systemName: "checkmark").fontWeight(.semibold) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)   // white rows, not blue link text
    }
}

/// Netflix-style overlay button: white when filled (the main action), dark with a white border otherwise;
/// fill draws the Up Next countdown across it.
private struct PhoneNetflixStyle: ButtonStyle {
    var filled = false
    var fill: Double? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.bold))
            .padding(.horizontal, 16).padding(.vertical, 10)
            .foregroundStyle(filled ? .black : .white)
            .background {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5).fill(filled ? AnyShapeStyle(.white) : AnyShapeStyle(.black.opacity(0.55)))
                    if let fill {
                        GeometryReader { g in
                            Rectangle().fill(Color.black.opacity(0.14)).frame(width: g.size.width * min(1, max(0, fill)))
                                .animation(.linear(duration: 1), value: fill)
                        }
                        .clipShape(.rect(cornerRadius: 5))
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(filled ? 0 : 0.8), lineWidth: 1.5))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
    }
}
#endif
