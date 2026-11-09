import Foundation

public enum SourceError: Error, Equatable { case unavailable }

public protocol SourceProvider: Sendable {
    var name: String { get }
    func candidates(for media: MediaRef) async throws -> [SourceCandidate]
}

/// Torrentio, called without any debrid key.
public struct TorrentioProvider: SourceProvider {
    public let name = "torrentio"
    let http: HTTPClient
    let log: AppLog
    static let base = "https://torrentio.strem.fun"

    public init(http: HTTPClient, log: AppLog) { self.http = http; self.log = log }

    struct Response: Decodable { let streams: [Stream] }
    struct Stream: Decodable {
        let name: String?
        let title: String?
        let description: String?
        let infoHash: String?
        let behaviorHints: Hints?
        struct Hints: Decodable { let filename: String? }
    }

    public func candidates(for media: MediaRef) async throws -> [SourceCandidate] {
        let path = switch media {
            case let .movie(_, imdb): "/stream/movie/\(imdb).json"
            case let .episode(_, imdb, s, e): "/stream/series/\(imdb):\(s):\(e).json"
        }
        let url = URL(string: Self.base + path)!
        let response: HTTPResponse
        do { response = try await http.send(URLRequest(url: url)) } catch {
            log.error("torrentio \(path) transport error: \(error.localizedDescription)")
            if let u = error as? URLError, [.notConnectedToInternet, .dataNotAllowed].contains(u.code) { throw u }
            throw SourceError.unavailable
        }
        guard response.isSuccess, let decoded = try? JSONDecoder().decode(Response.self, from: response.body) else {
            log.error("torrentio \(path) HTTP \(response.status), \(response.body.count) bytes, not a stream list")
            throw SourceError.unavailable
        }
        let result: [SourceCandidate] = decoded.streams.compactMap { s in
            guard let hash = s.infoHash?.lowercased(), hash.count == 40 else { return nil }
            let text = s.description ?? s.title ?? ""
            let firstLine = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
            return SourceCandidate(infoHash: hash, fileName: s.behaviorHints?.filename,
                                   releaseName: firstLine.isEmpty ? (s.behaviorHints?.filename ?? hash) : firstLine,
                                   sizeBytes: Self.parseSize(text), seeders: Self.parseSeeders(text),
                                   resolutionHint: Self.resolutionHint(s.name ?? ""), provider: name)
        }
        log.info("torrentio \(path): \(result.count) candidates")
        return result
    }

    static func resolutionHint(_ name: String) -> Resolution? {
        let n = name.lowercased()
        if n.contains("4k") || n.contains("2160p") { return .r2160 }
        if n.contains("1080p") { return .r1080 }
        if n.contains("720p") { return .r720 }
        return nil
    }

    static func parseSeeders(_ text: String) -> Int? {
        guard let m = text.firstMatch(of: /👤\s*([\d,]+)/) else { return nil }
        return Int(m.1.replacingOccurrences(of: ",", with: ""))
    }

    static func parseSize(_ text: String) -> Int64? {
        guard let m = text.firstMatch(of: /💾\s*([\d.,]+)\s*(GB|MB|TB)/) else { return nil }
        guard let value = Double(m.1.replacingOccurrences(of: ",", with: "")) else { return nil }
        let mult: Double = switch m.2 { case "TB": 1e12; case "GB": 1e9; default: 1e6 }
        return Int64((value * mult).rounded())
    }
}
