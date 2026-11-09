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

    public init(sources: [SourceProvider], debrid: DebridResolving, rules: @escaping @Sendable () -> QualityRules, log: AppLog,
                batchSize: Int = 5, maxCandidates: Int = 20) {
        self.sources = sources; self.debrid = debrid; self.rules = rules; self.log = log
        self.batchSize = batchSize; self.maxCandidates = maxCandidates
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
                var results = [ResolvedStream?](repeating: nil, count: batch.count)
                var firstError: Error?
                try await withThrowingTaskGroup(of: (Int, Result<DebridResult, Error>).self) { group in
                    for (i, item) in batch.enumerated() {
                        group.addTask { [debrid] in
                            do { return (i, .success(try await debrid.resolve(item.candidate, for: media))) }
                            catch { return (i, .failure(error)) }
                        }
                    }
                    for try await (i, result) in group {
                        switch result {
                        case let .success(.ready(stream)): results[i] = stream; readyThisRun.append(stream)
                        case .success(.notReady): break
                        case .success(.blocked): blocked += 1
                        case let .failure(e as DebridError) where e != .unavailable: firstError = firstError ?? e
                        case let .failure(e as CancellationError): firstError = firstError ?? e
                        case .failure: break   // one candidate failing (e.g. a 503) is just not ready
                        }
                    }
                }
                try Task.checkCancellation()
                if let firstError { throw firstError }
                let ready = results.compactMap { $0 }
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
