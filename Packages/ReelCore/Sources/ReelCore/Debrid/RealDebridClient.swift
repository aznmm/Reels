import Foundation

public struct ResolvedStream: Sendable, Equatable {
    public let url: URL
    public let torrentID: String
    public let fileName: String
    public let candidate: SourceCandidate
    public init(url: URL, torrentID: String, fileName: String, candidate: SourceCandidate) {
        self.url = url; self.torrentID = torrentID; self.fileName = fileName; self.candidate = candidate
    }
}
public enum DebridResult: Sendable, Equatable { case ready(ResolvedStream), notReady }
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
        struct File: Decodable { let id: Int; let path: String; let bytes: Int64 }
    }

    public func resolve(_ candidate: SourceCandidate, for media: MediaRef) async throws -> DebridResult {
        let added = try await call("torrents/addMagnet", form: [("magnet", "magnet:?xt=urn:btih:\(candidate.infoHash)")])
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
            if !r.isSuccess && r.status != 404 {
                log.error("rd \(path) HTTP \(r.status): \(String(decoding: r.body.prefix(200), as: UTF8.self))")
            }
            return r
        } catch AuthError.signedOut {
            throw DebridError.signedOut
        }
    }
}
