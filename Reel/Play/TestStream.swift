#if DEBUG
import Foundation
import ReelCore

/// Click-test only (Debug builds): play a public sample file instead of resolving through Real-Debrid.
/// Launch args: -ReelTestStream <url>  [-ReelAutoPlay office]
enum TestStream {
    static var url: URL? { UserDefaults.standard.string(forKey: "ReelTestStream").flatMap(URL.init(string:)) }

    static var autoPlay: PlayRequest? {
        guard UserDefaults.standard.string(forKey: "ReelAutoPlay") == "office" else { return nil }
        // The Office S2 E1: intro marked at 0–31 s on IntroDB, so Skip Intro shows at once.
        return PlayRequest(media: .episode(showTmdb: 2316, showImdb: "tt0386676", season: 2, episode: 1), resumeProgress: nil,
                           runtimeMinutes: 22, title: "The Office S2 E1", backdropPath: nil)
    }
}

struct FixedResolver: PlayResolving {
    let url: URL
    var stream: ResolvedStream {
        ResolvedStream(url: url, torrentID: "test", fileName: url.lastPathComponent,
                       candidate: SourceCandidate(infoHash: "test", fileName: url.lastPathComponent, releaseName: "Test 1080p",
                                                  sizeBytes: nil, seeders: nil, resolutionHint: .r1080, provider: "test"))
    }
    func candidates(for media: MediaRef) async throws -> [RankedCandidate] { [] }
    func resolve(_ media: MediaRef) async throws -> PlayPlan { PlayPlan(stream: stream, backups: []) }
    func resolve(_ candidate: RankedCandidate, for media: MediaRef) async throws -> ResolvedStream { stream }
    func release(_ streams: [ResolvedStream]) async {}
}

extension AppEnvironment { var testStreamActive: Bool { TestStream.url != nil } }
#else
extension AppEnvironment { var testStreamActive: Bool { false } }
#endif
