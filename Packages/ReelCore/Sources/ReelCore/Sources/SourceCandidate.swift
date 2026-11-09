import Foundation

public struct SourceCandidate: Sendable, Equatable, Identifiable {
    public let infoHash: String          // lowercase hex
    public let fileName: String?         // file name inside the torrent, when the source knows it
    public let releaseName: String       // one line, no newlines
    public let sizeBytes: Int64?
    public let seeders: Int?
    public let resolutionHint: Resolution?
    public let provider: String          // e.g. "torrentio"
    public var id: String { infoHash + (fileName ?? "") }

    public init(infoHash: String, fileName: String?, releaseName: String, sizeBytes: Int64?, seeders: Int?,
                resolutionHint: Resolution?, provider: String) {
        self.infoHash = infoHash; self.fileName = fileName; self.releaseName = releaseName
        self.sizeBytes = sizeBytes; self.seeders = seeders; self.resolutionHint = resolutionHint; self.provider = provider
    }
}
