import Foundation
import Observation

public enum PlayFlowState: Sendable, Equatable, CustomStringConvertible {
    case finding, starting, playing, failed(PlayFailure)
    public var description: String {
        switch self { case .finding: "finding"; case .starting: "starting"; case .playing: "playing"; case let .failed(f): "failed(\(f))" }
    }
}

public struct SkipPrompt: Sendable, Equatable {
    public let label: String   // "Skip Intro" / "Skip Recap"
    public let end: Double
}

/// One Play press: resolve → load → resume → scrobble, with one automatic switch to a backup file.
@MainActor @Observable public final class PlayFlowController {
    public private(set) var state: PlayFlowState = .finding
    public var segments: PlaybackSegments = .none
    public let media: MediaRef

    @ObservationIgnored let resumeProgress: Double?
    @ObservationIgnored let runtimeMinutes: Int?
    @ObservationIgnored let resolver: PlayResolving
    @ObservationIgnored let engine: any PlaybackEngine
    @ObservationIgnored let reporter: ScrobbleReporting
    @ObservationIgnored let segmentClient: SegmentClient?
    @ObservationIgnored let log: AppLog
    @ObservationIgnored let durationPoll: TimeInterval
    @ObservationIgnored private var resolveTask: Task<PlayPlan, Error>?
    @ObservationIgnored private var plan: PlayPlan?
    @ObservationIgnored private var usedBackup = false
    @ObservationIgnored private var switching = false
    @ObservationIgnored private var exited = false
    @ObservationIgnored private var reportedEnd = false
    @ObservationIgnored private var lastKnownTime: TimeInterval = 0
    @ObservationIgnored private var checkpointTask: Task<Void, Never>?
    @ObservationIgnored private var skipped = Set<Double>()

    public init(media: MediaRef, resumeProgress: Double?, runtimeMinutes: Int? = nil, resolver: PlayResolving, engine: any PlaybackEngine,
                reporter: ScrobbleReporting, segments: SegmentClient?, log: AppLog, durationPoll: TimeInterval = 0.25) {
        self.media = media; self.resumeProgress = resumeProgress; self.runtimeMinutes = runtimeMinutes
        self.resolver = resolver; self.engine = engine; self.reporter = reporter; self.segmentClient = segments
        self.log = log; self.durationPoll = durationPoll
    }

    public func start() async {
        state = .finding
        let pressed = Date()
        let task = Task { [resolver, media] in try await resolver.resolve(media) }
        resolveTask = task
        let plan: PlayPlan
        do {
            plan = try await task.value
        } catch is CancellationError {
            log.info("resolve cancelled for \(media.logName)")
            return
        } catch let f as PlayFailure {
            if !exited { state = .failed(f) }
            return
        } catch {
            if !exited { state = .failed(.nothingReady) }
            return
        }
        guard !exited else { await resolver.release([plan.stream] + plan.backups); return }
        self.plan = plan
        state = .starting
        if let segmentClient {
            Task { [weak self, media] in
                let s = await segmentClient.segments(for: media)
                self?.segments = s
            }
        }
        // R2: start near the spot using the catalog runtime, then correct with the real duration (R1: before scrobble start).
        let estimate = (resumeProgress ?? 0) / 100 * Double((runtimeMinutes ?? 0) * 60)
        await engine.load(url: plan.stream.url, startAt: estimate)
        await waitForDuration()
        guard !exited else { return }
        if case let .failed(message) = engine.status {
            // Try the backup here, at the resume spot, and only report start once something plays (R1).
            log.error("first file failed to start: \(message)")
            guard let backup = plan.backups.first else { log.error("stream failed twice for \(media.logName)"); state = .failed(.streamFailed); return }
            usedBackup = true
            log.info("trying backup at \(Int(estimate)) s: \(backup.fileName)")
            await engine.load(url: backup.url, startAt: estimate)
            await waitForDuration()
            guard !exited else { return }
            if case .failed = engine.status { log.error("stream failed twice for \(media.logName)"); state = .failed(.streamFailed); return }
        }
        if let p = resumeProgress, engine.duration > 0 {
            let target = p / 100 * engine.duration
            if abs(target - estimate) > 20 { await engine.seek(to: target) }
        }
        state = .playing
        log.info("playing \(media.logName) \(String(format: "%.1f", Date().timeIntervalSince(pressed))) s after Play; \(plan.stream.fileName)")
        await reporter.report(.start, media: media, progress: progressNow())
        startCheckpoints()
    }

    private func waitForDuration() async {
        while engine.duration <= 0, !exited {
            if case .failed = engine.status { return }
            try? await Task.sleep(for: .seconds(durationPoll))
        }
    }

    public func engineStatusChanged() {
        if engine.currentTime > 0 { lastKnownTime = engine.currentTime }
        switch engine.status {
        case .failed:
            // While starting, start() handles failures itself (so the backup also gets the resume spot).
            guard state == .playing, !switching else { return }
            if let backup = plan?.backups.first, !usedBackup {
                usedBackup = true
                switching = true
                log.info("switching to backup at \(Int(lastKnownTime)) s: \(backup.fileName)")
                Task {
                    await engine.load(url: backup.url, startAt: lastKnownTime)
                    switching = false
                }
            } else {
                log.error("stream failed twice for \(media.logName)")
                state = .failed(.streamFailed)
                checkpointTask?.cancel()
            }
        case .ended:
            guard !reportedEnd else { return }
            reportedEnd = true
            checkpointTask?.cancel()
            Task { [reporter, media] in await reporter.report(.stop, media: media, progress: 100) }
        default: break
        }
    }

    public func userPaused() async { await reporter.report(.pause, media: media, progress: progressNow()) }
    public func userResumed() async { await reporter.report(.start, media: media, progress: progressNow()) }
    public func appWentToBackground() async {
        guard state == .playing else { return }
        await reporter.report(.pause, media: media, progress: progressNow())
    }

    public func exit() async {
        guard !exited else { return }
        exited = true
        resolveTask?.cancel()
        checkpointTask?.cancel()
        if let plan {
            if !reportedEnd, engine.duration > 0 {
                await reporter.report(.stop, media: media, progress: progressNow())
            }
            engine.stop()
            await resolver.release([plan.stream] + plan.backups)
        }
    }

    // MARK: skip intro / recap (Kodi carry-over P4)
    public var skipPrompt: SkipPrompt? {
        guard state == .playing else { return nil }
        let t = engine.currentTime
        for r in segments.recaps where r.contains(t) && r.upperBound - t > 2 && !skipped.contains(r.upperBound) {
            return SkipPrompt(label: "Skip Recap", end: r.upperBound)
        }
        if let i = segments.intro, i.contains(t), i.upperBound - t > 2, !skipped.contains(i.upperBound) {
            return SkipPrompt(label: "Skip Intro", end: i.upperBound)
        }
        return nil
    }

    public func skip() async {
        guard let p = skipPrompt else { return }
        skipped.insert(p.end)
        log.info("\(p.label) → \(Int(p.end)) s")
        await engine.seek(to: p.end)
    }

    /// True once the credits start (or 90 s before the end without a credits time): Play Next shows (stage 4).
    public var creditsReached: Bool {
        guard state == .playing, engine.duration > 0 else { return false }
        // A credits time past the end means the segment was timed on a different cut: fall back to 90 s before the end.
        let start = segments.creditsStart.flatMap { $0 < engine.duration ? $0 : nil } ?? (engine.duration - 90)
        return engine.currentTime >= start
    }

    // MARK: helpers
    func progressNow() -> Double {
        guard engine.duration > 0 else { return resumeProgress ?? 0 }
        let t = engine.currentTime > 0 ? engine.currentTime : lastKnownTime
        return min(100, t / engine.duration * 100)
    }

    private func startCheckpoints() {
        checkpointTask?.cancel()
        checkpointTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self, !Task.isCancelled, self.engine.status == .playing else { continue }
                await self.reporter.checkpoint(media: self.media, progress: self.progressNow())
            }
        }
    }
}
