#if os(tvOS)
import SwiftUI
import ReelCore
import ReelPlayerKit

/// Stage 1 only: sign in to Real-Debrid, list ranked files for fixed titles, play them with the linked engine.
struct EngineTestScreen: View {
    @Environment(AppEnvironment.self) private var env
    @State private var signedIn = false
    @State private var account: String?
    @State private var showSignIn = false

    struct TestTitle: Identifiable, Hashable {
        let name: String; let media: MediaRef
        var id: String { media.key }
    }
    let titles: [TestTitle] = [
        .init(name: "Dune: Part Two", media: .movie(tmdb: 693134, imdb: "tt15239678")),
        .init(name: "Oppenheimer", media: .movie(tmdb: 872585, imdb: "tt15398776")),
        .init(name: "Blade Runner 2049", media: .movie(tmdb: 335984, imdb: "tt1856101")),
        .init(name: "The Dark Knight", media: .movie(tmdb: 155, imdb: "tt0468569")),
        .init(name: "The Bear S01E01", media: .episode(showTmdb: 136315, showImdb: "tt14452776", season: 1, episode: 1)),
        .init(name: "Planet Earth II S01E01", media: .episode(showTmdb: 68595, showImdb: "tt5491994", season: 1, episode: 1)),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section("Real-Debrid") {
                    if signedIn {
                        Text(account.map { "Signed in as \($0)" } ?? "Signed in")
                        Button("Sign Out") { Task { await env.rdAuth.signOut(); await refresh() } }
                    } else {
                        Button("Sign In") { showSignIn = true }
                    }
                }
                Section("Test titles · \(env.makeEngineName())") {
                    ForEach(titles) { t in
                        NavigationLink(t.name, value: t)
                    }
                }
            }
            .navigationTitle("Engine Test")
            .navigationDestination(for: TestTitle.self) { CandidateList(title: $0) }
        }
        .task { await refresh() }
        .fullScreenCover(isPresented: $showSignIn) {
            DeviceSignInSheet(service: "Real-Debrid", start: { try await env.rdAuth.startSignIn() },
                              wait: { try await env.rdAuth.waitForApproval() }) { ok in
                showSignIn = false
                Task { await refresh() }
            }
        }
    }

    private func refresh() async {
        signedIn = await env.rdAuth.isSignedIn
        guard signedIn else { account = nil; return }
        if let a = try? await env.debrid.account() {
            account = "\(a.username)\(a.isPremium ? "" : " (not premium)")"
            env.log.info("Real-Debrid signed in as \(a.username), premium=\(a.isPremium)")
        }
    }
}

#endif

extension AppEnvironment {
    func makeEngineName() -> String {
        #if canImport(AetherEngine)
        "AetherEngine"
        #else
        "KSPlayer"
        #endif
    }
}

#if os(tvOS)

private struct CandidateList: View {
    @Environment(AppEnvironment.self) private var env
    let title: EngineTestScreen.TestTitle
    @State private var candidates: [RankedCandidate] = []
    @State private var message = "Finding files…"
    @State private var playing: ResolvedStream?
    @State private var resolving: String?

    var body: some View {
        List {
            if candidates.isEmpty { Text(message) }
            ForEach(candidates) { c in
                Button { Task { await resolve(c) } } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(c.candidate.releaseName).font(.callout).lineLimit(1)
                        Text(describe(c)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .overlay(alignment: .trailing) { if resolving == c.id { ProgressView() } }
            }
        }
        .navigationTitle(title.name)
        .task {
            do {
                candidates = Array(try await env.resolver.candidates(for: title.media).prefix(15))
                if candidates.isEmpty { message = "No candidates passed the quality rules." }
            } catch { message = "Error: \(error)" }
        }
        .fullScreenCover(item: $playing) { stream in
            TestPlayer(title: title.name, stream: stream) { playing = nil }
        }
    }

    private func describe(_ c: RankedCandidate) -> String {
        let i = c.info
        var parts = [i.resolution.label, i.codec.rawValue.uppercased(), i.source.rawValue]
        if !i.hdr.isEmpty { parts.append(i.hdr.map(\.rawValue).sorted().joined(separator: "+")) }
        if !i.audio.isEmpty { parts.append(i.audio.map(\.rawValue).sorted().joined(separator: "+")) }
        if let s = c.candidate.sizeBytes { parts.append(String(format: "%.1f GB", Double(s) / 1e9)) }
        if let seeds = c.candidate.seeders { parts.append("👤 \(seeds)") }
        if let container = i.container { parts.append(container) }
        return parts.joined(separator: " · ")
    }

    private func resolve(_ c: RankedCandidate) async {
        resolving = c.id
        defer { resolving = nil }
        do { playing = try await env.resolver.resolve(c, for: title.media) }
        catch { message = "Not ready on Real-Debrid (\(error))"; env.log.info("ENGINE-TEST not ready: \(c.candidate.releaseName)") }
    }
}

extension ResolvedStream: @retroactive Identifiable { public var id: String { torrentID } }

/// Full-screen test player: time, Play/Pause, ±10 s, down for audio/subtitles.
private struct TestPlayer: View {
    @Environment(AppEnvironment.self) private var env
    let title: String
    let stream: ResolvedStream
    let onClose: () -> Void
    @State private var engine: (any PlayerEngine)?
    @State private var showTracks = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            if let engine { engine.makeView() }
            if let engine {
                HStack {
                    Text(stream.fileName).lineLimit(1)
                    Spacer()
                    Text("\(format(engine.currentTime)) / \(format(engine.duration)) · \(String(describing: engine.status))")
                }
                .font(.caption).padding(20).background(.black.opacity(0.6)).padding(40)
            }
            if showTracks, let engine { TrackPicker(engine: engine).transition(.move(edge: .top)) }
        }
        .focusable()
        .onPlayPauseCommand { guard let engine else { return }; engine.status == .playing ? engine.pause() : engine.play() }
        .tvMoveCommand { dir in
            guard let engine else { return }
            switch dir {
            case .left: Task { await engine.seek(to: engine.currentTime - 10) }
            case .right: Task { await engine.seek(to: engine.currentTime + 10) }
            case .down: withAnimation { showTracks = true }
            case .up: withAnimation { showTracks = false }
            default: break
            }
        }
        .onExitCommand {
            if showTracks { withAnimation { showTracks = false }; return }
            close()
        }
        .task {
            let e = env.makeEngine()
            engine = e
            await e.load(url: stream.url, startAt: 0)
        }
    }

    private func close() {
        if let engine {
            let d = engine.diagnostics.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            env.log.info("ENGINE-TEST \(engine.engineName) \(title) \(stream.candidate.releaseName) first-frame=\(engine.diagnostics["firstFrame"] ?? "?") stalls=\(engine.diagnostics["stalls"] ?? "0") diagnostics=\(d) watched=\(Int(engine.currentTime))s")
            engine.stop()
        }
        Task { await env.resolver.release([stream]) }
        onClose()
    }

    private func format(_ t: TimeInterval) -> String {
        let s = Int(max(0, t)); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct TrackPicker: View {
    let engine: any PlayerEngine
    var body: some View {
        HStack(alignment: .top, spacing: 60) {
            VStack(alignment: .leading) {
                Text("Subtitles").font(.headline)
                Button { engine.selectSubtitle(id: nil) } label: { row("Off", engine.selectedSubtitleID == nil) }
                ForEach(engine.subtitleTracks) { t in
                    Button { engine.selectSubtitle(id: t.id) } label: { row(t.title, engine.selectedSubtitleID == t.id) }
                }
            }
            VStack(alignment: .leading) {
                Text("Audio").font(.headline)
                ForEach(engine.audioTracks) { t in
                    Button { engine.selectAudio(id: t.id) } label: { row(t.title, engine.selectedAudioID == t.id) }
                }
            }
        }
        .padding(40).frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial).frame(maxHeight: .infinity, alignment: .top)
    }
    func row(_ title: String, _ selected: Bool) -> some View {
        HStack { Image(systemName: "checkmark").opacity(selected ? 1 : 0); Text(title) }
    }
}
#endif
