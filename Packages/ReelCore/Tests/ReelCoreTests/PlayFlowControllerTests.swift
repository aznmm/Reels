import Foundation
import Testing
@testable import ReelCore

actor FakeResolver: PlayResolving {
    var plan: PlayPlan?
    var failure: PlayFailure?
    var suspend = false
    var sawCancel = false
    var released: [ResolvedStream] = []
    init(plan: PlayPlan? = nil, failure: PlayFailure? = nil, suspend: Bool = false) { self.plan = plan; self.failure = failure; self.suspend = suspend }
    func candidates(for media: MediaRef) async throws -> [RankedCandidate] { [] }
    func resolve(_ media: MediaRef) async throws -> PlayPlan {
        if suspend {
            do { while true { try await Task.sleep(for: .seconds(0.02)) } } catch { sawCancel = true; throw CancellationError() }
        }
        if let failure { throw failure }
        return plan!
    }
    func resolve(_ candidate: RankedCandidate, for media: MediaRef) async throws -> ResolvedStream { throw PlayFailure.nothingReady }
    func release(_ streams: [ResolvedStream]) async { released += streams }
}

actor RecordingReporter: ScrobbleReporting {
    var events: [(ScrobbleAction, Double)] = []
    var checkpoints: [Double] = []
    func report(_ action: ScrobbleAction, media: MediaRef, progress: Double) async { events.append((action, progress)) }
    func checkpoint(media: MediaRef, progress: Double) async { checkpoints.append(progress) }
    func flushQueue() async {}
    var actions: [ScrobbleAction] { events.map(\.0) }
}

func stream(_ n: String) -> ResolvedStream {
    ResolvedStream(url: URL(string: "https://rd/\(n)")!, torrentID: "t\(n)", fileName: "\(n).mkv",
                   candidate: SourceCandidate(infoHash: n, fileName: nil, releaseName: n, sizeBytes: nil, seeders: nil, resolutionHint: nil, provider: "x"))
}

@MainActor
struct PlayFlowControllerTests {
    let media = MediaRef.movie(tmdb: 1, imdb: "tt1")

    func make(_ resolver: FakeResolver, engine: FakePlaybackEngine, reporter: RecordingReporter, resume: Double? = nil, runtime: Int? = nil) -> PlayFlowController {
        PlayFlowController(media: media, resumeProgress: resume, runtimeMinutes: runtime, resolver: resolver, engine: engine,
                           reporter: reporter, segments: nil, log: testLog, durationPoll: 0.01, loadTimeout: 0.2)
    }

    @Test func resumesAfterDurationKnown() async throws {
        let engine = FakePlaybackEngine()
        let reporter = RecordingReporter()
        let c = make(FakeResolver(plan: PlayPlan(stream: stream("a"), backups: [])), engine: engine, reporter: reporter, resume: 42)
        engine.onSeek = { [weak c] _ in engine.stateWhenSeeked.append("\(c?.state ?? .finding)") }
        let task = Task { await c.start() }
        try await Task.sleep(for: .seconds(0.05))
        engine.duration = 6000
        await task.value
        #expect(engine.seeks == [2520])
        #expect(engine.stateWhenSeeked == ["starting"])
        #expect(c.state == .playing)
        #expect(await reporter.actions == [.start])
        #expect(await reporter.events.first?.1 == 42)
    }

    @Test func resumeUsesRuntimeToStartNearTheSpot() async throws {
        let engine = FakePlaybackEngine()
        engine.duration = 7300
        let c = make(FakeResolver(plan: PlayPlan(stream: stream("a"), backups: [])), engine: engine, reporter: RecordingReporter(), resume: 50, runtime: 120)
        await c.start()
        #expect(engine.loads.first?.1 == 3600)
        #expect(engine.seeks == [3650])   // 50% of the real duration differs by > 20 s
    }

    @Test func switchesToBackupOnce() async throws {
        let engine = FakePlaybackEngine(); engine.duration = 6000
        let c = make(FakeResolver(plan: PlayPlan(stream: stream("a"), backups: [stream("b")])), engine: engine, reporter: RecordingReporter())
        await c.start()
        engine.currentTime = 600
        c.engineStatusChanged()
        engine.status = .failed("boom")
        c.engineStatusChanged()
        try await Task.sleep(for: .seconds(0.05))
        #expect(engine.loads.last?.0.absoluteString == "https://rd/b")
        #expect(engine.loads.last?.1 == 600)
        engine.status = .failed("boom again")
        c.engineStatusChanged()
        #expect(c.state == .failed(.streamFailed))
    }

    @Test func firstFileFailingKeepsTheResumeSpot() async {   // final review F3
        let engine = FakePlaybackEngine(); engine.durationAfterLoad = 3000
        let a = stream("a"), b = stream("b")
        engine.failURLs = [a.url]
        let reporter = RecordingReporter()
        let c = make(FakeResolver(plan: PlayPlan(stream: a, backups: [b])), engine: engine, reporter: reporter, resume: 40, runtime: 50)
        await c.start()
        #expect(c.state == .playing)
        #expect(engine.loads.last?.0 == b.url)
        #expect(engine.loads.last?.1 == 1200)                 // backup starts at the resume spot, not at 0
        #expect(await reporter.events.first.map { [$0.0 == .start, $0.1 == 40] } == [true, true])
    }

    @Test func startThatNeverLoadsRetriesFromTheBeginning() async {   // on the TV: 94% of TMDb's 22 min is past the file's end
        let engine = FakePlaybackEngine(); engine.durationAfterLoad = 1219; engine.hangWhenStartingAfter = 1219
        let c = make(FakeResolver(plan: PlayPlan(stream: stream("a"), backups: [stream("b")])), engine: engine, reporter: RecordingReporter(), resume: 94, runtime: 22)
        await c.start()
        #expect(c.state == .playing)
        #expect(engine.loads.map(\.0.absoluteString) == ["https://rd/a", "https://rd/a"])
        #expect(engine.loads.map(\.1) == [1240.8, 0])
        #expect(abs((engine.seeks.last ?? 0) - 1145.86) < 0.01)   // then the resume spot from the real length
    }

    @Test func loadThatNeverFinishesTriesTheBackupThenFails() async {
        let engine = FakePlaybackEngine(); engine.hangWhenStartingAfter = -1   // every load hangs
        let c = make(FakeResolver(plan: PlayPlan(stream: stream("a"), backups: [stream("b")])), engine: engine, reporter: RecordingReporter())
        await c.start()
        #expect(engine.loads.map(\.0.absoluteString) == ["https://rd/a", "https://rd/b"])
        #expect(c.state == .failed(.streamFailed))
    }

    @Test func noBackupFailsImmediately() async {
        let engine = FakePlaybackEngine(); engine.duration = 6000
        let c = make(FakeResolver(plan: PlayPlan(stream: stream("a"), backups: [])), engine: engine, reporter: RecordingReporter())
        await c.start()
        engine.status = .failed("boom")
        c.engineStatusChanged()
        #expect(c.state == .failed(.streamFailed))
    }

    @Test func exitDuringFindingCancels() async throws {
        let engine = FakePlaybackEngine()
        let resolver = FakeResolver(suspend: true)
        let c = make(resolver, engine: engine, reporter: RecordingReporter())
        let task = Task { await c.start() }
        try await Task.sleep(for: .seconds(0.05))
        await c.exit()
        await task.value
        #expect(await resolver.sawCancel)
        #expect(engine.loads.isEmpty)
        #expect(c.state == .finding)
    }

    @Test func exitReportsStopAndReleases() async {
        let engine = FakePlaybackEngine(); engine.duration = 6000
        let reporter = RecordingReporter()
        let resolver = FakeResolver(plan: PlayPlan(stream: stream("a"), backups: [stream("b")]))
        let c = make(resolver, engine: engine, reporter: reporter)
        await c.start()
        engine.currentTime = 3000
        await c.exit()
        #expect(await reporter.events.last.map { [$0.0 == .stop, $0.1 == 50] } == [true, true])
        #expect(await resolver.released.map(\.torrentID) == ["tb"])   // the file you watched stays, so Resume finds it again
        #expect(engine.stopped)
    }

    @Test func endedReportsStopAt100() async throws {
        let engine = FakePlaybackEngine(); engine.duration = 6000
        let reporter = RecordingReporter()
        let c = make(FakeResolver(plan: PlayPlan(stream: stream("a"), backups: [])), engine: engine, reporter: reporter)
        await c.start()
        engine.status = .ended
        c.engineStatusChanged()
        try await Task.sleep(for: .seconds(0.05))
        #expect(await reporter.events.last.map { [$0.0 == .stop, $0.1 == 100] } == [true, true])
    }

    @Test func mapsResolverFailure() async {
        let c = make(FakeResolver(failure: .nothingReady), engine: FakePlaybackEngine(), reporter: RecordingReporter())
        await c.start()
        #expect(c.state == .failed(.nothingReady))
    }

    @Test func backgroundSendsPause() async {
        let engine = FakePlaybackEngine(); engine.duration = 1000
        let reporter = RecordingReporter()
        let c = make(FakeResolver(plan: PlayPlan(stream: stream("a"), backups: [])), engine: engine, reporter: reporter)
        await c.start()
        engine.currentTime = 250
        await c.appWentToBackground()
        #expect(await reporter.events.last.map { [$0.0 == .pause, $0.1 == 25] } == [true, true])
    }

    @Test func skipPromptFollowsSegments() async {
        let engine = FakePlaybackEngine(); engine.duration = 3000
        let c = make(FakeResolver(plan: PlayPlan(stream: stream("a"), backups: [])), engine: engine, reporter: RecordingReporter())
        await c.start()
        c.segments = PlaybackSegments(intro: 60...95, recaps: [0...40], creditsStart: 2800)
        engine.currentTime = 10
        #expect(c.skipPrompt?.label == "Skip Recap")
        engine.currentTime = 70
        #expect(c.skipPrompt?.label == "Skip Intro")
        engine.currentTime = 93.5
        #expect(c.skipPrompt == nil)   // under 2 s left: not worth a button
        await c.skip()
        engine.currentTime = 70
        await c.skip()
        #expect(engine.seeks.last == 95)
        #expect(c.creditsReached == false)
        engine.currentTime = 2810
        #expect(c.creditsReached)
    }

    @Test func creditsTimeBeyondTheFileFallsBackTo90sBeforeEnd() async {
        let engine = FakePlaybackEngine(); engine.duration = 1300
        let c = make(FakeResolver(plan: PlayPlan(stream: stream("a"), backups: [])), engine: engine, reporter: RecordingReporter())
        await c.start()
        c.segments = PlaybackSegments(intro: nil, recaps: [], creditsStart: 5000)   // wrong cut of the episode
        engine.currentTime = 1200
        #expect(c.creditsReached == false)
        engine.currentTime = 1215
        #expect(c.creditsReached)
    }
}

struct PlayButtonModelTests {
    @Test func titles() {
        let a = PlayButtonModel.make(progress: 35, runtimeMinutes: 120, episode: nil)
        #expect(a.primaryTitle == "Resume 42:00" && a.showsPlayFromStart && a.resumeProgress == 35)
        #expect(PlayButtonModel.make(progress: 1, runtimeMinutes: 120, episode: nil).primaryTitle == "Play")
        #expect(PlayButtonModel.make(progress: 1, runtimeMinutes: 120, episode: nil).resumeProgress == nil)
        #expect(PlayButtonModel.make(progress: 85, runtimeMinutes: 120, episode: nil).primaryTitle == "Play")
        #expect(PlayButtonModel.make(progress: 50, runtimeMinutes: 150, episode: nil).primaryTitle == "Resume 1:15:00")
        #expect(PlayButtonModel.make(progress: nil, runtimeMinutes: 47, episode: EpisodeKey(season: 2, episode: 6)).primaryTitle == "Play S2 E6")
        #expect(PlayButtonModel.make(progress: 25.6, runtimeMinutes: 47, episode: EpisodeKey(season: 2, episode: 5)).primaryTitle == "Resume S2 E5 12:01")
        #expect(PlayButtonModel.make(progress: 30, runtimeMinutes: nil, episode: nil).primaryTitle == "Resume")
    }
}

struct NextEpisodeTests {
    let seasons = [SeasonSummary(number: 1, episodeCount: 10, name: "S1"), SeasonSummary(number: 2, episodeCount: 8, name: "S2"),
                   SeasonSummary(number: 3, episodeCount: 0, name: "S3"), SeasonSummary(number: 0, episodeCount: 5, name: "Specials")]
    @Test func nextInSeasonThenNextSeasonThenNone() {
        #expect(NextEpisode.after(season: 1, episode: 3, seasons: seasons) == EpisodeKey(season: 1, episode: 4))
        #expect(NextEpisode.after(season: 1, episode: 10, seasons: seasons) == EpisodeKey(season: 2, episode: 1))
        #expect(NextEpisode.after(season: 2, episode: 8, seasons: seasons) == nil)   // season 3 announced, no episodes
        #expect(NextEpisode.after(season: 0, episode: 2, seasons: seasons) == nil)   // no Play Next out of specials
    }

    @Test func neverIntoAnEpisodeThatHasNotAired() {   // final review F4
        let last = EpisodeKey(season: 2, episode: 4)
        #expect(NextEpisode.after(season: 2, episode: 3, seasons: seasons, lastAired: last) == EpisodeKey(season: 2, episode: 4))
        #expect(NextEpisode.after(season: 2, episode: 4, seasons: seasons, lastAired: last) == nil)
        #expect(NextEpisode.after(season: 1, episode: 10, seasons: seasons, lastAired: last) == EpisodeKey(season: 2, episode: 1))
    }
}
