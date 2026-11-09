import Foundation

public struct ResolvedStream: Sendable, Equatable {
    public let url: URL
    public let torrentID: String
    public let fileName: String
    public let candidate: SourceCandidate
    /// Already in the user's Real-Debrid account before this play (Kodi's, or one Reel kept): never deleted.
    public let fromAccount: Bool
    public init(url: URL, torrentID: String, fileName: String, candidate: SourceCandidate, fromAccount: Bool = false) {
        self.url = url; self.torrentID = torrentID; self.fileName = fileName; self.candidate = candidate; self.fromAccount = fromAccount
    }
}
/// blocked: Real-Debrid refuses this file (HTTP 451, "infringing_file").
public enum DebridResult: Sendable, Equatable { case ready(ResolvedStream), notReady, blocked }
public enum DebridError: Error, Equatable { case signedOut, premiumExpired, unavailable }
public struct RDAccount: Sendable, Equatable {
    public let username: String
    public let isPremium: Bool
    public let premiumUntil: Date?
}

public protocol DebridResolving: Sendable {
    func resolve(_ candidate: SourceCandidate, for media: MediaRef) async throws -> DebridResult
    func delete(torrentID: String) async
}

/// Readiness by add → select → check → unrestrict (instantAvailability is dead). Not-ready torrents are deleted.
public actor RealDebridClient: DebridResolving {
    static let rest = "https://api.real-debrid.com/rest/1.0/"
    let http: HTTPClient
    let auth: RealDebridAuth
    let log: AppLog
    let pollDelay: TimeInterval
    let sleep: @Sendable (TimeInterval) async throws -> Void
    /// Files Real-Debrid refused (451) since launch: answered at once next time instead of asking (and waiting on rate limits) again.
    var refused = Set<String>()

    public init(http: HTTPClient, auth: RealDebridAuth, log: AppLog, pollDelay: TimeInterval = 1,
                sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.http = http; self.auth = auth; self.log = log; self.pollDelay = pollDelay; self.sleep = sleep
    }

    public func account() async throws -> RDAccount {
        let r = try await call("user")
        guard let j = jsonObject(r.body), let name = j["username"] as? String else { throw DebridError.unavailable }
        let until = (j["expiration"] as? String).flatMap { s -> Date? in
            let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
        }
        return RDAccount(username: name, isPremium: (j["type"] as? String) == "premium", premiumUntil: until)
    }

    struct Info: Decodable {
        let status: String
        let files: [File]?
        let links: [String]?
        struct File: Decodable { let id: Int; let path: String; let bytes: Int64; var selected: Int? }
    }

    struct Owned: Decodable { let id: String; let hash: String; let status: String }
    private var owned: (at: Date, list: Task<[Owned], Never>)?

    /// The account's torrents, read once per 30 s and shared by the candidates checked in parallel.
    func accountTorrents() async -> [Owned] {
        if let owned, Date().timeIntervalSince(owned.at) < 30 { return await owned.list.value }
        let list = Task { () -> [Owned] in
            guard let r = try? await self.call("torrents?limit=1000"), r.isSuccess else { return [] }
            return (try? JSONDecoder().decode([Owned].self, from: r.body)) ?? []
        }
        owned = (Date(), list)
        return await list.value
    }

    /// A finished torrent already in the account with this file selected: play its link, no add.
    /// Real-Debrid refuses to add some files again (HTTP 451, "infringing_file") but still plays the ones you have.
    private func fromAccount(_ candidate: SourceCandidate, for media: MediaRef) async -> ResolvedStream? {
        guard let mine = await accountTorrents().first(where: { $0.hash.lowercased() == candidate.infoHash.lowercased() && $0.status == "downloaded" }),
              let info = try? await info(mine.id), let links = info.links else { return nil }
        let selected = (info.files ?? []).filter { $0.selected == 1 }
        guard selected.count == links.count,
              let file = EpisodeFileMatcher.pick(selected.map { DebridFile(id: $0.id, path: $0.path, bytes: $0.bytes) }, for: media, preferredFileName: candidate.fileName),
              let index = selected.firstIndex(where: { $0.id == file.id }),
              let un = try? await call("unrestrict/link", form: [("link", links[index])]),
              let j = jsonObject(un.body), let dl = (j["download"] as? String).flatMap(URL.init(string:)) else { return nil }
        let name = (j["filename"] as? String) ?? (file.path as NSString).lastPathComponent
        log.info("rd \(candidate.infoHash.prefix(8)) [\(mine.id)] from your account: \(name)")
        return ResolvedStream(url: dl, torrentID: mine.id, fileName: name, candidate: candidate, fromAccount: true)
    }

    public func resolve(_ candidate: SourceCandidate, for media: MediaRef) async throws -> DebridResult {
        if let stream = await fromAccount(candidate, for: media) { return .ready(stream) }
        try Task.checkCancellation()
        let hash = candidate.infoHash.lowercased()
        if refused.contains(hash) { return .blocked }
        let added = try await call("torrents/addMagnet", form: [("magnet", "magnet:?xt=urn:btih:\(candidate.infoHash)")])
        if added.status == 451 {
            refused.insert(hash)
            log.info("rd \(candidate.infoHash.prefix(8)) blocked by Real-Debrid (451)")
            return .blocked
        }
        guard let id = jsonObject(added.body)?["id"] as? String else { throw DebridError.unavailable }
        let tag = "rd \(candidate.infoHash.prefix(8)) [\(id)]"
        do {
            var info = try await self.info(id)
            var polls = 0
            while ["magnet_conversion", "queued", "downloading"].contains(info.status) && polls < 3 {
                polls += 1
                try await sleep(pollDelay)
                info = try await self.info(id)
            }
            var fileName = candidate.fileName ?? candidate.releaseName
            if info.status == "waiting_files_selection" {
                let files = (info.files ?? []).map { DebridFile(id: $0.id, path: $0.path, bytes: $0.bytes) }
                guard let file = EpisodeFileMatcher.pick(files, for: media, preferredFileName: candidate.fileName) else {
                    log.info("\(tag) no matching file for \(media.logName); deleting")
                    await delete(torrentID: id)
                    return .notReady
                }
                fileName = (file.path as NSString).lastPathComponent
                _ = try await call("torrents/selectFiles/\(id)", form: [("files", "\(file.id)")])
                info = try await self.info(id)
                polls = 0
                while info.status != "downloaded" && ["magnet_conversion", "queued", "downloading", "waiting_files_selection"].contains(info.status) && polls < 3 {
                    polls += 1
                    try await sleep(pollDelay)
                    info = try await self.info(id)
                }
            } else if let only = info.files?.first, info.files?.count == 1 {
                fileName = (only.path as NSString).lastPathComponent
            }
            guard info.status == "downloaded", let link = info.links?.first else {
                log.info("\(tag) not ready (\(info.status)); deleting")
                await delete(torrentID: id)
                return .notReady
            }
            let un = try await call("unrestrict/link", form: [("link", link)])
            guard let j = jsonObject(un.body), let dl = (j["download"] as? String).flatMap(URL.init(string:)) else {
                await delete(torrentID: id)
                return .notReady
            }
            let name = (j["filename"] as? String) ?? fileName
            log.info("\(tag) ready: \(name)")
            return .ready(ResolvedStream(url: dl, torrentID: id, fileName: name, candidate: candidate))
        } catch {
            // Any failure after the add (Back pressed, timeout, HTTP error) removes the torrent again.
            await deleteUncancelled(id)
            if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    /// Runs the DELETE outside the current task: a cancelled task would abort its own cleanup request.
    func deleteUncancelled(_ id: String) async {
        await Task { await self.delete(torrentID: id) }.value
    }

    public func delete(torrentID: String) async {
        do {
            let r = try await call("torrents/delete/\(torrentID)", method: "DELETE")
            log.info("rd deleted \(torrentID) (HTTP \(r.status))")
        } catch {
            log.error("rd delete \(torrentID) failed: \(error)")
        }
    }

    private func info(_ id: String) async throws -> Info {
        let r = try await call("torrents/info/\(id)")
        guard let info = try? JSONDecoder().decode(Info.self, from: r.body) else { throw DebridError.unavailable }
        return info
    }

    /// One REST call with Bearer auth. 401 → one refresh + retry. 403 → premium check.
    private func call(_ path: String, form: [(String, String)]? = nil, method: String? = nil) async throws -> HTTPResponse {
        func build(_ token: String) -> URLRequest {
            let url = URL(string: Self.rest + path)!
            var r = form.map { formRequest(url, $0) } ?? URLRequest(url: url)
            if let method { r.httpMethod = method }
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return r
        }
        do {
            var r = try await http.send(build(try await auth.accessToken()))
            if r.status == 401 {
                r = try await http.send(build(try await auth.refreshAfterUnauthorized()))
            }
            if r.status == 403 && path != "user" {
                let account = try? await self.account()
                if account?.isPremium == false { throw DebridError.premiumExpired }
                throw DebridError.unavailable
            }
            if r.status == 401 { throw DebridError.signedOut }
            if r.status >= 500 || r.status == 429 {
                log.error("rd \(method ?? (form == nil ? "GET" : "POST")) \(path) HTTP \(r.status)")
                throw DebridError.unavailable
            }
            if !r.isSuccess && r.status != 404 && r.status != 451 {
                log.error("rd \(path) HTTP \(r.status): \(String(decoding: r.body.prefix(200), as: UTF8.self))")
            }
            return r
        } catch AuthError.signedOut {
            throw DebridError.signedOut
        }
    }
}
