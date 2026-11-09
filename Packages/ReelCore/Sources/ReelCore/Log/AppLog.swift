import Foundation

/// Small rotating text log in Library/Caches/reel.log. Every message is redacted before writing.
public final class AppLog: Sendable {
    public static let shared: AppLog = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return AppLog(fileURL: caches.appending(path: "reel.log"))
    }()

    private let fileURL: URL
    private let oldURL: URL
    private let maxBytes: Int
    private let queue = DispatchQueue(label: "com.azanmahmood.reel.log")

    public init(fileURL: URL, maxBytes: Int = 1_000_000) {
        self.fileURL = fileURL
        self.oldURL = fileURL.deletingLastPathComponent()
            .appending(path: fileURL.deletingPathExtension().lastPathComponent + ".old." + fileURL.pathExtension)
        self.maxBytes = maxBytes
    }

    public func info(_ message: String) { write("INFO", message) }
    public func error(_ message: String) { write("ERROR", message) }

    /// Blocks until every queued line is on disk (tests, app exit).
    public func flush() { queue.sync {} }

    private func write(_ level: String, _ message: String) {
        let line = "\(Self.timestamp()) \(level) \(Self.redact(message))\n"
        #if DEBUG
        print(line, terminator: "")
        #endif
        queue.async { [fileURL, oldURL, maxBytes] in
            let fm = FileManager.default
            let data = Data(line.utf8)
            let size = (try? fm.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
            if size > 0, size + data.count > maxBytes {
                try? fm.removeItem(at: oldURL)
                try? fm.moveItem(at: fileURL, to: oldURL)
            }
            if !fm.fileExists(atPath: fileURL.path) {
                fm.createFile(atPath: fileURL.path, contents: data)
                return
            }
            guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }

    private static func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f.string(from: Date())
    }

    private static let secretKeys = "access_token|refresh_token|client_secret|device_code|code"
    nonisolated(unsafe) private static let patterns: [(Regex<AnyRegexOutput>, String)] = [
        (try! Regex(#"Bearer\s+[^\s"',}]+"#), "Bearer <redacted>"),
        (try! Regex(#""(\#(secretKeys))"\s*:\s*"[^"]*""#), "\"$1\":\"<redacted>\""),
        (try! Regex(#"\b(\#(secretKeys))=[^&\s"]*"#), "$1=<redacted>"),
    ]

    public static func redact(_ text: String) -> String {
        var out = text
        for (regex, template) in patterns {
            out = out.replacing(regex) { match in
                var result = template
                if match.output.count > 1, let group = match.output[1].substring {
                    result = result.replacingOccurrences(of: "$1", with: String(group))
                }
                return result
            }
        }
        return out
    }
}
