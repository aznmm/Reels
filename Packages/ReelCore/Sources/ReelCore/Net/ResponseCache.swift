import Foundation
import CryptoKit

/// Disk cache with a TTL, keyed by request URL.
public final class ResponseCache: Sendable {
    let directory: URL
    let ttl: TimeInterval
    let now: @Sendable () -> Date

    public init(directory: URL, ttl: TimeInterval = 3 * 3600, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory; self.ttl = ttl; self.now = now
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func file(_ key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: hash)
    }

    public func data(for key: String) -> Data? {
        guard let blob = try? Data(contentsOf: file(key)), blob.count >= 8 else { return nil }
        let stamp = blob.prefix(8).withUnsafeBytes { $0.loadUnaligned(as: Double.self) }
        guard now().timeIntervalSince1970 - stamp < ttl else { return nil }
        return blob.dropFirst(8)
    }

    public func store(_ data: Data, for key: String) {
        var stamp = now().timeIntervalSince1970
        var blob = Data(bytes: &stamp, count: 8)
        blob.append(data)
        try? blob.write(to: file(key), options: .atomic)
    }

    public func clear() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}
