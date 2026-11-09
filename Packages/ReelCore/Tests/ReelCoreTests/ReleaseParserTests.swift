import Testing
@testable import ReelCore

struct ParserCase: Sendable, CustomTestStringConvertible {
    let name: String; let hint: Resolution?; let res: Resolution; let codec: VideoCodec; let source: ReleaseSource
    let hdr: Set<HDRFormat>; let audio: Set<AudioFormat>; let is3D: Bool; let container: String?
    var testDescription: String { name }
}

let parserCases: [ParserCase] = [
    .init(name: "Dune.Part.Two.2024.2160p.WEB-DL.DV.HDR10.DDP5.1.Atmos.H265-FLUX.mkv", hint: nil, res: .r2160, codec: .hevc, source: .webdl, hdr: [.dolbyVision, .hdr10], audio: [.eac3, .atmos], is3D: false, container: "mkv"),
    .init(name: "The.Dark.Knight.2008.1080p.BluRay.x264.DTS-HD.MA.5.1-FGT", hint: nil, res: .r1080, codec: .avc, source: .bluray, hdr: [], audio: [.dtsHD], is3D: false, container: nil),
    .init(name: "Oppenheimer 2023 2160p UHD BluRay REMUX HDR10+ HEVC TrueHD 7.1 Atmos", hint: nil, res: .r2160, codec: .hevc, source: .remux, hdr: [.hdr10Plus], audio: [.truehd, .atmos], is3D: false, container: nil),
    .init(name: "Movie.2024.HDCAM.x264-NOGRP", hint: nil, res: .sd, codec: .avc, source: .cam, hdr: [], audio: [], is3D: false, container: nil),
    .init(name: "Movie.2024.1080p.HDTS.x264", hint: nil, res: .r1080, codec: .avc, source: .telesync, hdr: [], audio: [], is3D: false, container: nil),
    .init(name: "Ghosts.S02E03.720p.HDTV.x264", hint: nil, res: .r720, codec: .avc, source: .hdtv, hdr: [], audio: [], is3D: false, container: nil),
    .init(name: "Avatar.2009.1080p.3D.HSBS.BluRay.x264", hint: nil, res: .r1080, codec: .avc, source: .bluray, hdr: [], audio: [], is3D: true, container: nil),
    .init(name: "Show.S01E01.2160p.WEB.AV1.Opus", hint: nil, res: .r2160, codec: .av1, source: .webdl, hdr: [], audio: [], is3D: false, container: nil),
    .init(name: "Some.Movie.2023.WEBRip.HEVC", hint: .r1080, res: .r1080, codec: .hevc, source: .webrip, hdr: [], audio: [], is3D: false, container: nil),
]

struct ReleaseParserTests {
    @Test(arguments: parserCases) func parses(_ c: ParserCase) {
        let info = ReleaseParser.parse(name: c.name, resolutionHint: c.hint)
        #expect(info.resolution == c.res)
        #expect(info.codec == c.codec)
        #expect(info.source == c.source)
        #expect(info.hdr == c.hdr)
        #expect(info.audio == c.audio)
        #expect(info.is3D == c.is3D)
        #expect(info.container == c.container)
    }

    @Test func passesSizeAndSeeders() {
        let info = ReleaseParser.parse(name: "X.1080p.WEB-DL", sizeBytes: 5_000, seeders: 7)
        #expect(info.sizeBytes == 5_000 && info.seeders == 7)
    }
}
