import Foundation

public struct PlayPlan: Sendable, Equatable {
    public let stream: ResolvedStream
    public var backups: [ResolvedStream]
    public init(stream: ResolvedStream, backups: [ResolvedStream]) { self.stream = stream; self.backups = backups }
}

public enum PlayFailure: Error, Equatable { case noInternet, debridNeedsAttention(String), sourceUnavailable, nothingReady, blocked, streamFailed }

public protocol PlayResolving: Sendable {
    func candidates(for media: MediaRef) async throws -> [RankedCandidate]
    func resolve(_ media: MediaRef) async throws -> PlayPlan
    func resolve(_ candidate: RankedCandidate, for media: MediaRef) async throws -> ResolvedStream
    func release(_ streams: [ResolvedStream]) async
}

/// One-click Play: gather, rank, resolve in concurrent batches, keep the highest-ranked ready file.
public actor PlayResolver: PlayResolving {
    let sources: [SourceProvider]
    let debrid: DebridResolving
    let rules: @Sendable () -> QualityRules
    let log: AppLog
    let batchSize: Int
    let maxCandidates: Int
    /// After the best file is known, how long to wait for quicker ones to become backups.
    let backupGrace: TimeInterval

    public init(sources: [SourceProvider], debrid: DebridResolving, rules: @escaping @Sendable () -> QualityRules, log: AppLog,
                batchSize: Int = 5, maxCandidates: Int = 20, backupGrace: TimeInterval = 1) {
        self.sources = sources; self.debrid = debrid; self.rules = rules; self.log = log
        self.batchSize = batchSize; self.maxCandidates = maxCandidates; self.backupGrace = backupGrace
    }

    public func candidates(for media: MediaRef) async throws -> [RankedCandidate] {
        var all: [SourceCandidate] = []
        var failures: [Error] = []
        await withTaskGroup(of: Result<[SourceCandidate], Error>.self) { group in
            for source in sources {
                group.addTask { do { return .success(try await source.candidates(for: media)) } catch { return .failure(error) } }
            }
            for await result in group {
                switch result { case let .success(c): all += c; case let .failure(e): failures.append(e) }
            }
        }
        if all.isEmpty, !failures.isEmpty, failures.count == sources.count {
            if failures.contains(where: Self.isOffline) { throw PlayFailure.noInternet }
            throw PlayFailure.sourceUnavailable
        }
        var seen = Set<String>()
        let unique = all.filter { seen.insert($0.id).inserted }
        let parsed = unique.map { c in
            (c, ReleaseParser.parse(name: c.fileName ?? c.releaseName, resolutionHint: c.resolutionHint, sizeBytes: c.sizeBytes, seeders: c.seeders))
        }
        // Torrentio's release line is often richer than the file name; merge both.
        let merged = parsed.map { c, fileInfo -> (SourceCandidate, ReleaseInfo) in
            var info = ReleaseParser.parse(name: c.releaseName, resolutionHint: c.resolutionHint, sizeBytes: c.sizeBytes, seeders: c.seeders)
            if info.resolution == .sd || (c.resolutionHint == nil && fileInfo.resolution > info.resolution) { info.resolution = fileInfo.resolution }
            if info.codec == .other { info.codec = fileInfo.codec }
            if info.source == .unknown { info.source = fileInfo.source }
            info.hdr.formUnion(fileInfo.hdr); info.audio.formUnion(fileInfo.audio)
            info.is3D = info.is3D || fileInfo.is3D
            info.foreignAudio = info.foreignAudio || fileInfo.foreignAudio
            info.likelyBlocked = info.likelyBlocked || fileInfo.likelyBlocked
            info.container = fileInfo.container ?? info.container
            return (c, info)
        }
        let ranked = SourceRanker.rank(merged, rules: rules())
        log.info("\(media.logName): \(unique.count) candidates, \(ranked.count) after quality rules")
        return ranked
    }

    public func resolve(_ media: MediaRef) async throws -> PlayPlan {
        let start = Date()
        let ranked = Array(try await candidates(for: media).prefix(maxCandidates))
        var readyThisRun: [ResolvedStream] = []
        var blocked = 0
        do {
            for batchStart in stride(from: 0, to: ranked.count, by: batchSize) {
                try Task.checkCancellation()
                let batch = Array(ranked[batchStart..<min(batchStart + batchSize, ranked.count)])
                let outcome = await check(batch, for: media)
                readyThisRun += outcome.ready
                blocked += outcome.blocked
                try Task.checkCancellation()
                if let firstError = outcome.error { throw firstError }
                let ready = outcome.ready
                if let best = ready.first {
                    log.info("play resolved \(media.logName) in \(String(format: "%.1f", Date().timeIntervalSince(start))) s: \(best.candidate.releaseName) → \(best.fileName); \(ready.count - 1) backups")
                    return PlayPlan(stream: best, backups: Array(ready.dropFirst()))
                }
            }
        } catch {
            // Clean up every torrent this run made ready, in tasks that the cancellation can't abort.
            let debrid = debrid, ready = readyThisRun
            log.info("resolve stopped for \(media.logName) (\(error)); deleting \(ready.count) ready torrents")
            await Task { for s in ready where !s.fromAccount { await debrid.delete(torrentID: s.torrentID) } }.value
            if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled { throw CancellationError() }
            if let e = error as? DebridError { throw Self.map(e) }
            throw error
        }
        if blocked > 0 && blocked == ranked.count {
            log.info("Real-Debrid blocks all \(blocked) files for \(media.logName)")
            throw PlayFailure.blocked
        }
        log.info("nothing ready for \(media.logName) after \(ranked.count) candidates (\(blocked) blocked)")
        throw PlayFailure.nothingReady
    }

    struct BatchOutcome { var ready: [ResolvedStream] = []; var blocked = 0; var error: Error? }

    /// Checks one batch in parallel and returns as soon as the best-ranked ready file is certain (everything
    /// ranked above it has answered), plus `backupGrace` for quick backups. Slower checks are cancelled, and any
    /// that still come back ready are deleted, so nothing is left in the account. Never throws: on cancel it
    /// returns what was ready so the caller can delete it.
    private func check(_ batch: [RankedCandidate], for media: MediaRef) async -> BatchOutcome {
        let debrid = debrid, grace = backupGrace
        let (events, sink) = AsyncStream.makeStream(of: (Int, Result<DebridResult, Error>).self)
        let tasks = batch.enumerated().map { i, item in
            Task { () -> Result<DebridResult, Error> in
                let r: Result<DebridResult, Error>
                do { r = .success(try await debrid.resolve(item.candidate, for: media)) } catch { r = .failure(error) }
                sink.yield((i, r))
                return r
            }
        }
        func readyStream(_ r: Result<DebridResult, Error>?) -> ResolvedStream? {
            if case let .success(.ready(s))? = r { return s }
            return nil
        }
        var results = [Result<DebridResult, Error>?](repeating: nil, count: batch.count)
        var out = BatchOutcome()
        await withTaskCancellationHandler {
            var graceStarted = false
            for await (i, result) in events {
                if i < 0 { break }   // the backup grace is over
                results[i] = result
                switch result {
                case .success(.blocked): out.blocked += 1
                case let .failure(e as DebridError) where e != .unavailable: out.error = out.error ?? e
                case let .failure(e as CancellationError): out.error = out.error ?? e
                default: break       // not ready, or one candidate failing (e.g. a 503)
                }
                if out.error != nil || !results.contains(where: { $0 == nil }) { break }
                if !graceStarted, let best = results.firstIndex(where: { readyStream($0) != nil }),
                   !results[..<best].contains(where: { $0 == nil }) {
                    graceStarted = true
                    Task { try? await Task.sleep(for: .seconds(grace)); sink.yield((-1, .success(.notReady))) }
                }
            }
        } onCancel: {
            for t in tasks { t.cancel() }
            sink.finish()
        }
        sink.finish()
        out.ready = results.compactMap(readyStream)
        let pending = tasks.indices.filter { results[$0] == nil }.map { tasks[$0] }
        if !pending.isEmpty {
            log.info("stopped waiting for \(pending.count) slower file(s)")
            for t in pending { t.cancel() }
            Task {
                for t in pending {
                    if let s = readyStream(await t.value), !s.fromAccount { await debrid.delete(torrentID: s.torrentID) }
                }
            }
        }
        return out
    }

    public func resolve(_ candidate: RankedCandidate, for media: MediaRef) async throws -> ResolvedStream {
        do {
            switch try await debrid.resolve(candidate.candidate, for: media) {
            case let .ready(stream): return stream
            case .notReady: throw PlayFailure.nothingReady
            case .blocked: throw PlayFailure.blocked
            }
        } catch let e as DebridError {
            throw Self.map(e)
        } catch let e as URLError {
            throw Self.isOffline(e) ? PlayFailure.noInternet : PlayFailure.nothingReady
        }
    }

    public func release(_ streams: [ResolvedStream]) async {
        for s in streams where !s.fromAccount { await debrid.delete(torrentID: s.torrentID) }
    }

    static func map(_ e: DebridError) -> PlayFailure {
        switch e {
        case .signedOut: .debridNeedsAttention("signed out")
        case .premiumExpired: .debridNeedsAttention("premium expired")
        case .unavailable: .nothingReady
        }
    }

    static func isOffline(_ error: Error) -> Bool {
        guard let u = error as? URLError else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(u.code)
    }
}
