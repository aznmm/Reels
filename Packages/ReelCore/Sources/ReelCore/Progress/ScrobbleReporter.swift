import Foundation

public protocol ScrobbleReporting: Sendable {
    func report(_ action: ScrobbleAction, media: MediaRef, progress: Double) async
    /// Local save while playing; sent to Trakt as a pause only if the app dies before a real pause/stop (Kodi carry-over R3).
    func checkpoint(media: MediaRef, progress: Double) async
    func flushQueue() async
}

/// Player events → Trakt scrobbles, with an on-disk queue for pause/stop events that failed.
public actor ScrobbleReporter: ScrobbleReporting {
    struct Event: Codable, Equatable { let action: ScrobbleAction; let media: MediaRef; let progress: Double; var isCheckpoint = false }
    let trakt: TraktScrobbling?
    let queueURL: URL
    let log: AppLog
    private var queue: [Event]

    public init(trakt: TraktScrobbling?, queueURL: URL, log: AppLog) {
        self.trakt = trakt; self.queueURL = queueURL; self.log = log
        queue = (try? JSONDecoder().decode([Event].self, from: Data(contentsOf: queueURL))) ?? []
    }

    public func report(_ action: ScrobbleAction, media: MediaRef, progress: Double) async {
        let p = min(max(progress, 0), 100)
        guard let trakt else { log.info("trakt signed out; dropped \(action.rawValue) \(media.logName)"); return }
        do {
            try await trakt.scrobble(action, media: media, progress: p)
            if action != .start { removeCheckpoint(media) }
            await flushQueue()
        } catch AuthError.signedOut {
            log.info("trakt signed out; dropped \(action.rawValue) \(media.logName)")
        } catch {
            guard action != .start, Self.isRetryable(error) else {
                log.error("trakt \(action.rawValue) failed, dropped: \(error)")
                return
            }
            removeCheckpoint(media)
            enqueue(Event(action: action, media: media, progress: p))
            log.info("trakt \(action.rawValue) queued (\(queue.count) waiting): \(error)")
        }
    }

    public func checkpoint(media: MediaRef, progress: Double) async {
        removeCheckpoint(media)
        enqueue(Event(action: .pause, media: media, progress: min(max(progress, 0), 100), isCheckpoint: true))
    }

    /// One flush at a time: the actor is re-entered at every await, and two flushes used to send the same
    /// event twice and then crash removing from an empty queue.
    private var flushing = false

    public func flushQueue() async {
        guard let trakt, !flushing else { return }
        flushing = true
        defer { flushing = false }
        while let event = queue.first {
            do {
                try await trakt.scrobble(event.action, media: event.media, progress: event.progress)
                remove(event)
                save()
                log.info("trakt sent queued \(event.action.rawValue) \(event.media.logName)\(event.isCheckpoint ? " (checkpoint)" : "")")
            } catch AuthError.signedOut {
                return
            } catch where Self.isRetryable(error) {
                return
            } catch {
                remove(event)
                save()
            }
        }
    }

    /// Removes this event (not just the first one: a checkpoint may have been cleared during the await).
    private func remove(_ event: Event) {
        if let i = queue.firstIndex(of: event) { queue.remove(at: i) }
    }

    /// Checkpoints are only sent at flush time from a previous run; the current run keeps them local.
    private func removeCheckpoint(_ media: MediaRef) {
        let before = queue.count
        queue.removeAll { $0.isCheckpoint && $0.media == media }
        if queue.count != before { save() }
    }

    private func enqueue(_ e: Event) {
        queue.append(e)
        if queue.count > 50 { queue.removeFirst(queue.count - 50) }
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: queueURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(queue).write(to: queueURL, options: .atomic)
    }

    static func isRetryable(_ error: Error) -> Bool {
        if error is URLError { return true }
        if case let TraktError.http(code) = error { return code >= 500 || code == 429 }
        return false
    }
}
