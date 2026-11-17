import SwiftUI
import ReelCore

/// Spec "Choose Source": the ranked list (quality, size, source). Picking one plays that file only.
struct ChooseSourceView: View {
    @Environment(AppEnvironment.self) private var env
    let request: PlayRequest
    @State private var candidates: [RankedCandidate]?
    @State private var error: String?
    /// The root cover runs this screen's task twice when it swaps in from the player (seen on the TV).
    @State private var loadStarted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text("Choose a Source").font(.title2.bold())
            Text(request.title).foregroundStyle(.secondary)
            if let error {
                Text(error).font(.title3)
                Button("Back") { env.choosingSource = nil }
            } else if let candidates {
                if candidates.isEmpty {
                    Text("No sources found for this title.").font(.title3)
                    Button("Back") { env.choosingSource = nil }
                }
                List(candidates) { c in
                    Button {
                        var r = request
                        r.chosen = c
                        env.choosingSource = nil
                        env.playing = r
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(Self.headline(c)).font(.headline)
                            Text(c.candidate.releaseName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            } else {
                ProgressView("Finding sources…")
            }
        }
        .padding(80)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.black.ignoresSafeArea())
        .tvExitCommand { env.choosingSource = nil }
        .task {
            guard !loadStarted else { return }
            loadStarted = true
            do { candidates = try await env.resolver.candidates(for: request.media) }
            catch { self.error = "Couldn't load the source list. Check the internet connection and try again." }
        }
    }

    static func headline(_ c: RankedCandidate) -> String {
        let i = c.info
        var parts = [i.resolution.label]
        let hdr: [HDRFormat: String] = [.dolbyVision: "Dolby Vision", .hdr10Plus: "HDR10+", .hdr10: "HDR10", .hlg: "HLG"]
        parts += [HDRFormat.dolbyVision, .hdr10Plus, .hdr10, .hlg].filter(i.hdr.contains).compactMap { hdr[$0] }
        let source: [ReleaseSource: String] = [.remux: "REMUX", .bluray: "Blu-ray", .webdl: "WEB-DL", .webrip: "WEBRip", .hdtv: "HDTV"]
        if let s = source[i.source] { parts.append(s) }
        let audio: [AudioFormat: String] = [.atmos: "Atmos", .truehd: "TrueHD", .dtsHD: "DTS-HD", .dts: "DTS", .eac3: "DD+", .ac3: "DD", .aac: "AAC"]
        if let a = [AudioFormat.atmos, .truehd, .dtsHD, .dts, .eac3, .ac3, .aac].first(where: i.audio.contains) { parts.append(audio[a]!) }
        if let b = i.sizeBytes { parts.append(ByteCountFormatter.string(fromByteCount: b, countStyle: .file)) }
        if let s = i.seeders { parts.append("\(s) seeds") }
        return parts.joined(separator: " · ")
    }
}

/// Plays exactly the chosen file: no backups, no batch search.
struct ChosenResolver: PlayResolving {
    let base: any PlayResolving
    let chosen: RankedCandidate
    func candidates(for media: MediaRef) async throws -> [RankedCandidate] { try await base.candidates(for: media) }
    func resolve(_ media: MediaRef) async throws -> PlayPlan { PlayPlan(stream: try await base.resolve(chosen, for: media), backups: []) }
    func resolve(_ candidate: RankedCandidate, for media: MediaRef) async throws -> ResolvedStream { try await base.resolve(candidate, for: media) }
    func release(_ streams: [ResolvedStream]) async { await base.release(streams) }
}
