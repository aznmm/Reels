import Foundation
import Testing
@testable import ReelCore

actor FakeTrakt: TraktScrobbling {
    enum Mode { case ok, offline, signedOut, serverError }
    var mode: Mode = .ok
    var sent: [(ScrobbleAction, MediaRef, Double)] = []
    var failAfter: Int? = nil
    func set(_ m: Mode) { mode = m }
    func setFailAfter(_ n: Int?) { failAfter = n }
    func scrobble(_ action: ScrobbleAction, media: MediaRef, progress: Double) async throws {
        if let n = failAfter, sent.count >= n { throw URLError(.notConnectedToInternet) }
        switch mode {
        case .ok: sent.append((action, media, progress))
        case .offline: throw URLError(.notConnectedToInternet)
        case .signedOut: throw AuthError.signedOut
        case .serverError: throw TraktError.http(503)
        }
    }
    var sentActions: [ScrobbleAction] { sent.map(\.0) }
}

struct ProgressReporterTests {
    let m1 = MediaRef.movie(tmdb: 1, imdb: "tt1")
    let m2 = MediaRef.movie(tmdb: 2, imdb: "tt2")
    func reporter(_ t: FakeTrakt, url: URL = tempDir().appending(path: "queue.json")) -> ScrobbleReporter {
        ScrobbleReporter(trakt: t, queueURL: url, log: testLog)
    }

    @Test func queuesStopWhenOffline() async {
        let t = FakeTrakt(); await t.set(.offline)
        let r = reporter(t)
        await r.report(.stop, media: m1, progress: 50)
        await t.set(.ok)
        await r.flushQueue()
        #expect(await t.sentActions == [.stop])
    }
    @Test func dropsStartWhenOffline() async {
        let t = FakeTrakt(); await t.set(.offline)
        let r = reporter(t)
        await r.report(.start, media: m1, progress: 5)
        await t.set(.ok)
        await r.flushQueue()
        #expect(await t.sent.isEmpty)
    }
    @Test func dropsWhenSignedOut() async {
        let t = FakeTrakt(); await t.set(.signedOut)
        let r = reporter(t)
        await r.report(.stop, media: m1, progress: 50)
        await t.set(.ok)
        await r.flushQueue()
        #expect(await t.sent.isEmpty)
    }
    @Test func capsQueueAt50() async {
        let t = FakeTrakt(); await t.set(.serverError)
        let r = reporter(t)
        for i in 0..<55 { await r.report(.pause, media: .movie(tmdb: i, imdb: "tt\(i)"), progress: 10) }
        await t.set(.ok)
        await r.flushQueue()
        let sent = await t.sent
        #expect(sent.count == 50)
        #expect(sent.first?.1 == .movie(tmdb: 5, imdb: "tt5"))
    }
    @Test func flushPreservesOrderAndStopsAtFailure() async {
        let t = FakeTrakt(); await t.set(.offline)
        let r = reporter(t)
        await r.report(.pause, media: m1, progress: 10)
        await r.report(.stop, media: m2, progress: 20)
        await t.set(.ok); await t.setFailAfter(1)
        await r.flushQueue()
        #expect(await t.sent.map(\.1) == [m1])
        await t.setFailAfter(nil)
        await r.flushQueue()
        #expect(await t.sent.map(\.1) == [m1, m2])
    }
    @Test func overlappingFlushesSendEachEventOnce() async {   // final review F8
        let t = FakeTrakt(); await t.set(.offline)
        let r = reporter(t)
        await r.report(.pause, media: m1, progress: 10)
        await r.report(.stop, media: m2, progress: 20)
        await t.set(.ok)
        async let a: Void = r.flushQueue()
        async let b: Void = r.flushQueue()
        _ = await (a, b)
        await r.flushQueue()
        #expect(await t.sent.map(\.1) == [m1, m2])
    }

    @Test func clampsProgress() async {
        let t = FakeTrakt()
        await reporter(t).report(.stop, media: m1, progress: 130)
        #expect(await t.sent.first?.2 == 100)
    }
    @Test func leftoverCheckpointIsSentAtNextLaunch() async {
        let url = tempDir().appending(path: "queue.json")
        let t = FakeTrakt()
        let r = reporter(t, url: url)
        await r.checkpoint(media: m1, progress: 33)
        await r.checkpoint(media: m1, progress: 34)
        #expect(await t.sent.isEmpty)
        // app killed here; next launch:
        await reporter(t, url: url).flushQueue()
        #expect(await t.sent.map(\.0) == [.pause])
        #expect(await t.sent.first?.2 == 34)
    }
    @Test func successfulStopClearsCheckpoint() async {
        let url = tempDir().appending(path: "queue.json")
        let t = FakeTrakt()
        let r = reporter(t, url: url)
        await r.checkpoint(media: m1, progress: 33)
        await r.report(.stop, media: m1, progress: 40)
        await reporter(t, url: url).flushQueue()
        #expect(await t.sentActions == [.stop])
    }
}
