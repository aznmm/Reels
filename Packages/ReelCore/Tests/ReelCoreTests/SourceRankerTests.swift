import Testing
@testable import ReelCore

func cand(_ name: String, gb: Double? = nil, seeders: Int? = nil, hash: String? = nil) -> (SourceCandidate, ReleaseInfo) {
    let size = gb.map { Int64($0 * 1_000_000_000) }
    let c = SourceCandidate(infoHash: hash ?? String(name.hashValue, radix: 16), fileName: nil, releaseName: name,
                            sizeBytes: size, seeders: seeders, resolutionHint: nil, provider: "test")
    return (c, ReleaseParser.parse(name: name, sizeBytes: size, seeders: seeders))
}

struct SourceRankerTests {
    func names(_ r: [RankedCandidate]) -> [String] { r.map(\.candidate.releaseName) }

    @Test func dropsExcludedKinds() {
        let r = SourceRanker.rank([cand("A.1080p.HDCAM.x264"), cand("B.1080p.3D.BluRay.x264"), cand("C.DVDRip.x264"), cand("D.2160p.WEB.AV1")], rules: .default)
        #expect(r.isEmpty)
    }
    @Test func prefers4KThen1080() {
        let r = SourceRanker.rank([cand("A.1080p.BluRay.x264", gb: 10, seeders: 500), cand("B.2160p.WEB-DL.x265", gb: 15, seeders: 5)], rules: .default)
        #expect(names(r) == ["B.2160p.WEB-DL.x265", "A.1080p.BluRay.x264"])
    }
    @Test func honours1080First() {
        var rules = QualityRules.default; rules.topResolution = .r1080
        let r = SourceRanker.rank([cand("A.1080p.BluRay.x264", gb: 10, seeders: 500), cand("B.2160p.WEB-DL.x265", gb: 15, seeders: 5)], rules: rules)
        #expect(names(r).first == "A.1080p.BluRay.x264")
    }
    @Test func drops720WhenBetterExists() {
        let r = SourceRanker.rank([cand("A.720p.BluRay.x264"), cand("B.1080p.WEB-DL.x264")], rules: .default)
        #expect(names(r) == ["B.1080p.WEB-DL.x264"])
    }
    @Test func keeps720AsLastResort() {
        #expect(names(SourceRanker.rank([cand("A.720p.BluRay.x264")], rules: .default)) == ["A.720p.BluRay.x264"])
        var rules = QualityRules.default; rules.allow720Fallback = false
        #expect(SourceRanker.rank([cand("A.720p.BluRay.x264")], rules: rules).isEmpty)
    }
    @Test func hugeRemuxSortsLast() {
        let r = SourceRanker.rank([cand("R.2160p.BluRay.REMUX.HEVC", gb: 62, seeders: 50), cand("B.2160p.BluRay.x265", gb: 20, seeders: 10), cand("W.2160p.WEB-DL.x265", gb: 15, seeders: 10)], rules: .default)
        #expect(names(r) == ["B.2160p.BluRay.x265", "W.2160p.WEB-DL.x265", "R.2160p.BluRay.REMUX.HEVC"])
    }
    @Test func sourceThenSeedersThenSweetSpot() {
        let r = SourceRanker.rank([cand("Big.1080p.BluRay.x264", gb: 60, seeders: 100), cand("Web.1080p.WEB-DL.x264", gb: 5, seeders: 900), cand("Small.1080p.BluRay.x264", gb: 9, seeders: 100)], rules: .default)
        #expect(names(r) == ["Small.1080p.BluRay.x264", "Big.1080p.BluRay.x264", "Web.1080p.WEB-DL.x264"])
    }
    @Test func preferNonDolbyVision() {
        var rules = QualityRules.default; rules.preferNonDolbyVision = true
        let r = SourceRanker.rank([cand("D.2160p.WEB-DL.DV.x265", gb: 15, seeders: 90), cand("H.2160p.WEB-DL.HDR.x265", gb: 15, seeders: 10)], rules: rules)
        #expect(names(r).first == "H.2160p.WEB-DL.HDR.x265")
    }
}
