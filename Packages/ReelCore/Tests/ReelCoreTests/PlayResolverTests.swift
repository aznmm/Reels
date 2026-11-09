import Foundation
import Testing
@testable import ReelCore

struct FakeSource: SourceProvider {
    let name = "fake"
    let items: [SourceCandidate]
    var error: Error? = nil
    func candidates(for media: MediaRef) async throws -> [SourceCandidate] {
        if let error { throw error }
        return items
    }
}

/// Behaviour per info hash: ready after a delay, notReady, throw, or suspend until cancelled.
actor FakeDebrid: DebridResolving {
    /// lateReady: ignores being cancelled and still comes back ready (an add that finished as Reel moved on).
    enum Mode { case ready(delay: TimeInterval), lateReady, notReady, blocked, fail(DebridError), suspend }
    var modes: [String: Mode]
    var resolveCalls: [String] = []
    var deleted: [String] = []
    init(_ modes: [String: Mode]) { self.modes = modes }

    func resolve(_ c: SourceCandidate, for media: MediaRef) async throws -> DebridResult {
        resolveCalls.append(c.infoHash)
        switch modes[c.infoHash] ?? .notReady {
        case let .ready(delay):
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            return .ready(ResolvedStream(url: URL(string: "https://x/\(c.infoHash)")!, torrentID: "t-\(c.infoHash)", fileName: c.releaseName, candidate: c))
        case .lateReady:
            try? await Task.sleep(for: .seconds(0.3))
            return .ready(ResolvedStream(url: URL(string: "https://x/\(c.infoHash)")!, torrentID: "t-\(c.infoHash)", fileName: c.releaseName, candidate: c))
        case .notReady: return .notReady
        case .blocked: return .blocked
        case let .fail(e): throw e
        case .suspend:
            while true { try await Task.sleep(for: .seconds(0.05)) }
        }
    }
    func delete(torrentID: String) async { deleted.append(torrentID) }
}

/// Candidates named so they rank in order: c1 (most seeders) first.
func ranked(_ n: Int) -> [SourceCandidate] {
    (1...n).map { i in SourceCandidate(infoHash: "h\(i)", fileName: nil, releaseName: "Movie.1080p.BluRay.x264.\(i)",
                                       sizeBytes: 10_000_000_000, seeders: 1000 - i, resolutionHint: nil, provider: "fake") }
}

struct PlayResolverTests {
    let media = MediaRef.movie(tmdb: 1, imdb: "tt1")
    func resolver(_ sources: [SourceProvider], _ debrid: FakeDebrid) -> PlayResolver {
        PlayResolver(sources: sources, debrid: debrid, rules: { .default }, log: testLog)
    }

    @Test func everyFileBlockedSaysSo() async throws {   // on the TV: R.J. Decker S2 E5, every add answered 451
        let debrid = FakeDebrid(["h1": .blocked, "h2": .blocked, "h3": .blocked])
        await #expect(throws: PlayFailure.blocked) { try await resolver([FakeSource(items: ranked(3))], debrid).resolve(media) }
        let some = FakeDebrid(["h1": .blocked, "h2": .notReady, "h3": .blocked])
        await #expect(throws: PlayFailure.nothingReady) { try await resolver([FakeSource(items: ranked(3))], some).resolve(media) }
    }

    @Test func releaseKeepsTorrentsThatWereAlreadyInTheAccount() async {
        let debrid = FakeDebrid([:])
        let c = ranked(2)
        let mine = ResolvedStream(url: URL(string: "https://x/1")!, torrentID: "NEW", fileName: "a", candidate: c[0])
        let theirs = ResolvedStream(url: URL(string: "https://x/2")!, torrentID: "OLD", fileName: "b", candidate: c[1], fromAccount: true)
        await resolver([], debrid).release([mine, theirs])
        #expect(await debrid.deleted == ["NEW"])
    }

    @Test func returnsAsSoonAsTheBestIsReady() async throws {   // on the TV: from the account in 0.4 s, played after 6.7 s
        let debrid = FakeDebrid(["h1": .ready(delay: 0), "h2": .ready(delay: 0.02), "h3": .ready(delay: 5)])
        let r = PlayResolver(sources: [FakeSource(items: ranked(3))], debrid: debrid, rules: { .default }, log: testLog, backupGrace: 0.2)
        let start = Date()
        let plan = try await r.resolve(media)
        #expect(Date().timeIntervalSince(start) < 1)
        #expect(plan.stream.candidate.infoHash == "h1")
        #expect(plan.backups.map(\.candidate.infoHash) == ["h2"])   // a quick one still becomes the backup
    }

    @Test func aFileThatComesBackAfterwardsIsDeleted() async throws {
        let debrid = FakeDebrid(["h1": .ready(delay: 0), "h2": .lateReady])
        let r = PlayResolver(sources: [FakeSource(items: ranked(2))], debrid: debrid, rules: { .default }, log: testLog, backupGrace: 0.05)
        let plan = try await r.resolve(media)
        #expect(plan.backups.isEmpty)
        try await Task.sleep(for: .seconds(0.6))
        #expect(await debrid.deleted == ["t-h2"])
    }

    @Test func picksHighestRankedReadyNotFirstToAnswer() async throws {
        let debrid = FakeDebrid(["h1": .ready(delay: 0.2), "h2": .ready(delay: 0)])
        let plan = try await resolver([FakeSource(items: ranked(2))], debrid).resolve(media)
        #expect(plan.stream.candidate.infoHash == "h1")
        #expect(plan.backups.map(\.candidate.infoHash) == ["h2"])
    }

    @Test func movesToNextBatch() async throws {
        let debrid = FakeDebrid(["h6": .ready(delay: 0)])
        let plan = try await resolver([FakeSource(items: ranked(7))], debrid).resolve(media)
        #expect(plan.stream.candidate.infoHash == "h6")
    }

    @Test func capsAtMaxCandidates() async throws {
        let debrid = FakeDebrid([:])
        await #expect(throws: PlayFailure.nothingReady) { try await resolver([FakeSource(items: ranked(30))], debrid).resolve(media) }
        #expect(await debrid.resolveCalls.count == 20)
    }

    @Test func mapsFailures() async throws {
        await #expect(throws: PlayFailure.sourceUnavailable) {
            try await resolver([FakeSource(items: [], error: SourceError.unavailable)], FakeDebrid([:])).resolve(media)
        }
        await #expect(throws: PlayFailure.noInternet) {
            try await resolver([FakeSource(items: [], error: URLError(.notConnectedToInternet))], FakeDebrid([:])).resolve(media)
        }
        await #expect(throws: PlayFailure.debridNeedsAttention("premium expired")) {
            try await resolver([FakeSource(items: ranked(2))], FakeDebrid(["h1": .fail(.premiumExpired)])).resolve(media)
        }
        await #expect(throws: PlayFailure.nothingReady) {
            try await resolver([FakeSource(items: [])], FakeDebrid([:])).resolve(media)
        }
    }

    @Test func cancelDeletesReadyTorrents() async throws {
        let debrid = FakeDebrid(["h1": .ready(delay: 0), "h2": .suspend])
        let r = resolver([FakeSource(items: ranked(2))], debrid)
        let task = Task { try await r.resolve(media) }
        try await Task.sleep(for: .seconds(0.2))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await debrid.deleted.contains("t-h1"))
    }

    @Test func singleCandidateNotReadyThrows() async throws {
        let r = resolver([FakeSource(items: ranked(1))], FakeDebrid([:]))
        let c = try await r.candidates(for: media)
        await #expect(throws: PlayFailure.nothingReady) { try await r.resolve(c[0], for: media) }
    }
}
