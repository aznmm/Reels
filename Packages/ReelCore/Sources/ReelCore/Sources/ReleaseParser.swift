import Foundation

public enum Resolution: Int, Sendable, Comparable, Codable {
    case sd = 0, r720 = 720, r1080 = 1080, r2160 = 2160
    public static func < (a: Resolution, b: Resolution) -> Bool { a.rawValue < b.rawValue }
    public var label: String { switch self { case .sd: "SD"; case .r720: "720p"; case .r1080: "1080p"; case .r2160: "4K" } }
}
public enum VideoCodec: String, Sendable, Codable { case hevc, avc, av1, other }
public enum ReleaseSource: String, Sendable, Codable { case remux, bluray, webdl, webrip, hdtv, cam, telesync, telecine, screener, unknown }
public enum HDRFormat: String, Sendable, Hashable, Codable { case dolbyVision, hdr10Plus, hdr10, hlg }
public enum AudioFormat: String, Sendable, Hashable, Codable { case atmos, truehd, dtsHD, dts, eac3, ac3, aac }

public struct ReleaseInfo: Sendable, Equatable {
    public var resolution: Resolution
    public var codec: VideoCodec
    public var source: ReleaseSource
    public var hdr: Set<HDRFormat>
    public var audio: Set<AudioFormat>
    public var is3D: Bool
    public var sizeBytes: Int64?
    public var seeders: Int?
    public var container: String?
    /// The name says the audio is a non-English dub (and doesn't also list English). Ranked last.
    public var foreignAudio = false
    /// The name has a tag Real-Debrid's filter refuses (since May 2026: WEB-DL, WEBRip, WEB.H264…). Tried last, never dropped.
    public var likelyBlocked = false
}

public enum ReleaseParser {
    static let containers: Set<String> = ["mkv", "mp4", "m4v", "mov", "avi", "ts", "m2ts", "webm"]
    /// Multi-part tokens joined before splitting on non-alphanumerics.
    static let joins: [(String, String)] = [
        ("hdr10+", "hdr10plus"), ("dd+", "ddplus"), ("web-dl", "webdl"), ("dts-hd", "dtshd"),
        ("blu-ray", "bluray"), ("h-265", "h265"), ("h-264", "h264"), ("e-ac-3", "eac3"), ("half-sbs", "halfsbs"),
    ]

    public static func parse(name: String, resolutionHint: Resolution? = nil, sizeBytes: Int64? = nil, seeders: Int? = nil) -> ReleaseInfo {
        var lower = name.lowercased()
        var container: String?
        if let dot = lower.lastIndex(of: "."), containers.contains(String(lower[lower.index(after: dot)...])) {
            container = String(lower[lower.index(after: dot)...])
            lower = String(lower[..<dot])
        }
        for (from, to) in joins { lower = lower.replacingOccurrences(of: from, with: " \(to) ") }
        let tokens = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let set = Set(tokens)
        func has(_ any: String...) -> Bool { any.contains { set.contains($0) } }
        func hasPrefix(_ p: String) -> Bool { tokens.contains { $0.hasPrefix(p) && $0.dropFirst(p.count).allSatisfy(\.isNumber) } }

        let resolution: Resolution =
            has("2160p", "4k", "uhd") ? .r2160 : has("1080p") ? .r1080 : has("720p") ? .r720 : (resolutionHint ?? .sd)

        let codec: VideoCodec =
            has("x265", "h265", "hevc") ? .hevc : has("x264", "h264", "avc") ? .avc : has("av1") ? .av1 : .other

        let source: ReleaseSource =
            has("remux") ? .remux :
            has("cam", "hdcam", "camrip") ? .cam :
            has("ts", "hdts", "telesync") ? .telesync :
            has("tc", "hdtc", "telecine") ? .telecine :
            has("scr", "screener", "dvdscr") ? .screener :
            has("bluray", "bdrip", "brrip") ? .bluray :
            has("webdl") ? .webdl : has("webrip") ? .webrip : has("web") ? .webdl :
            has("hdtv") ? .hdtv : .unknown

        var hdr = Set<HDRFormat>()
        let dolbyVisionPhrase = zip(tokens, tokens.dropFirst()).contains { $0 == "dolby" && $1 == "vision" }
        if has("dv", "dovi") || dolbyVisionPhrase { hdr.insert(.dolbyVision) }
        if has("hdr10plus") { hdr.insert(.hdr10Plus) }
        if has("hdr", "hdr10") { hdr.insert(.hdr10) }
        if has("hlg") { hdr.insert(.hlg) }

        var audio = Set<AudioFormat>()
        if has("atmos") { audio.insert(.atmos) }
        if has("truehd") { audio.insert(.truehd) }
        if has("dtshd") { audio.insert(.dtsHD) }
        if has("dts") || hasPrefix("dts") && !has("dtshd") { audio.insert(.dts) }
        if has("ddplus", "eac3") || hasPrefix("ddp") || hasPrefix("eac3") { audio.insert(.eac3) }
        if has("ac3") || hasPrefix("dd") && !hasPrefix("ddp") { audio.insert(.ac3) }
        if hasPrefix("aac") { audio.insert(.aac) }

        // English first (Kodi carry-over P6): a dub tag or a non-Latin title, unless English or the original track is listed too.
        let dubTags = ["dubbed", "dub", "latino", "castellano", "spanish", "espanol", "español", "truefrench", "french", "vff", "vfq",
                       "italian", "ita", "german", "rus", "russian", "ukr", "hindi", "tamil", "telugu", "hdrezka", "lostfilm",
                       "newstudio", "dublado", "lektor", "pldub", "hun", "czech", "turkish"]
        let nonLatin = name.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value > 0x24F }
        let listsEnglish = has("eng", "english", "en", "multi", "dual", "dl", "vo", "vost", "vostfr")
        let foreign = !listsEnglish && (nonLatin || dubTags.contains { set.contains($0) })

        return ReleaseInfo(resolution: resolution, codec: codec, source: source, hdr: hdr, audio: audio,
                           is3D: has("3d", "hsbs", "sbs", "halfsbs"), sizeBytes: sizeBytes, seeders: seeders, container: container,
                           foreignAudio: foreign, likelyBlocked: likelyBlocked(name))
    }

    /// Real-Debrid matches file names, case-sensitive for the WEB tags: "WEB.h264-ETHEL" and "web.h264" played on the TV,
    /// every "WEB-DL" was refused (HTTP 451). Pattern as reported by users in Nov 2026; Real-Debrid publishes none.
    static func likelyBlocked(_ name: String) -> Bool {
        name.contains("WEB-DL") || name.contains("WEB.x264") || name.contains("WEB.H264")
            || name.range(of: #"WEBRip|BDRip|HDRip|DVDRip|HDTV\.x264|HDTV\.XviD|BluRay\.x264|\d+p\.BluRay\.DTS"#,
                          options: [.regularExpression, .caseInsensitive]) != nil
    }
}
