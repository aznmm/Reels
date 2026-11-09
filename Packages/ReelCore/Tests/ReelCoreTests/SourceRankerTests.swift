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
        let r = SourceRanker.rank([cand("R.2160p.BluRay.REMUX.HEVC", gb: 62, seeders: 50), cand("B.2160p.BluRay.x265", gb: 20, seeders: 10), cand("W.2160p.WEB.x265", gb: 15, seeders: 10)], rules: .default)
        #expect(names(r) == ["B.2160p.BluRay.x265", "W.2160p.WEB.x265", "R.2160p.BluRay.REMUX.HEVC"])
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

struct LikelyBlockedTests {   // on the TV: Shrinking S3 E1, all 20 tried were WEB-DL and Real-Debrid refused every one (451)
    @Test func spotsNamesRealDebridFilters() {
        for name in ["Shrinking.S03E01.My.Bad.1080p.ATVP.WEB-DL.H.264-RGzsRutracker.mkv",
                     "Shrinking S03E01 My Bad 2160p ATVP WEB-DL DDP5 1 DV HDR H 265-NTb.mkv",
                     "Shrinking.S03E01.1080p.WEBRip.x265-KONTRAST.mkv", "Movie.2019.1080p.WEB.H264-GRP", "Movie.2019.1080p.BluRay.x264-SPARKS"] {
            #expect(ReleaseParser.parse(name: name).likelyBlocked, "\(name)")
        }
        for name in ["Shrinking.S03E01.1080p.x265-ELiTE.mkv", "Shrinking.S03E01.1080p.HEVC.x265-MeGusta.mkv",
                     "R.J.Decker.S02E05.1080p.WEB.h264-ETHEL.mkv", "shrinking.s03e01.720p.web.h264-sylix.mkv",
                     "The.Office.US.S02E01.1080p.BluRay.REMUX.AVC.DTS-HD.MA.5.1-NOGRP.mkv"] {   // the last three played on the TV
            #expect(!ReleaseParser.parse(name: name).likelyBlocked, "\(name)")
        }
    }

    @Test func triesLikelyPlayableFilesFirst() {
        let r = SourceRanker.rank([cand("Shrinking.S03E01.My.Bad.2160p.ATVP.WEB-DL.DDP5.1.Atmos.H.265-FLUX", gb: 9, seeders: 500),
                                   cand("Shrinking.S03E01.1080p.ATVP.WEB-DL.H.264-NTb", gb: 4, seeders: 300),
                                   cand("Shrinking.S03E01.1080p.x265-ELiTE", gb: 1, seeders: 20)], rules: .default)
        #expect(r.first?.candidate.releaseName == "Shrinking.S03E01.1080p.x265-ELiTE")
        #expect(r.count == 3)   // the others are still tried after it: the filter is a guess
    }
}

struct EnglishFirstTests {   // on the TV: R.J. Decker resumed in a dub (HDrezka release outranked an English WEB)
    @Test func spotsForeignDubs() {
        for name in ["Ар-Джей Декер / RJ Decker [S02] (2026) WEB-DL 1080p | HDrezka Studio", "Movie.2019.1080p.BluRay.Latino.x264",
                     "Movie 2019 1080p WEB-DL Castellano", "Movie.2019.iTALiAN.1080p.WEB-DL", "Movie.2019.1080p.Dubbed.WEB",
                     "Movie (2019) 1080p TRUEFRENCH BluRay", "Movie.2019.German.1080p.WEB.x264"] {
            #expect(ReleaseParser.parse(name: name).foreignAudio, "\(name)")
        }
        for name in ["R.J.Decker.S02E05.1080p.WEB.h264-ETHEL", "Batman v Superman (2016) 2160p H265 10 bit DV HDR10+ ita eng AC3 5.1",
                     "Movie.2019.MULTi.1080p.BluRay.x264", "Movie.2019.1080p.BluRay.x264-SPARKS", "Movie.2019.German.DL.1080p.WEB", "Show.S01.1080p.Dual.Audio.WEB"] {
            #expect(!ReleaseParser.parse(name: name).foreignAudio, "\(name)")
        }
    }

    @Test func englishReleaseBeatsADubEvenWithFewerSeedersOrLowerResolution() {
        let r = SourceRanker.rank([cand("Ар-Джей Декер [S02] (2026) WEB-DL 2160p | HDrezka Studio", gb: 20, seeders: 900),
                                   cand("R.J.Decker.S02E05.1080p.WEB.h264-ETHEL", gb: 3, seeders: 40)], rules: .default)
        #expect(r.first?.candidate.releaseName == "R.J.Decker.S02E05.1080p.WEB.h264-ETHEL")
    }

    @Test func picksEnglishAudio() {
        let spanish = PlayerTrack(id: 1, title: "Spanish", language: "spa")
        let english = PlayerTrack(id: 2, title: "English 5.1", language: "eng")
        #expect(AudioLanguage.englishTrack(in: [spanish, english], active: 1) == 2)
        #expect(AudioLanguage.englishTrack(in: [spanish, english], active: 2) == nil)            // already English
        #expect(AudioLanguage.englishTrack(in: [spanish], active: 1) == nil)                     // no English: leave it
        #expect(AudioLanguage.englishTrack(in: [spanish, PlayerTrack(id: 3, title: "English", language: nil)], active: 1) == 3)
        #expect(AudioLanguage.englishTrack(in: [PlayerTrack(id: 4, title: "Track 1", language: "en-US"), spanish], active: nil) == nil)
        #expect(AudioLanguage.englishTrack(in: [spanish, PlayerTrack(id: 4, title: "Track 2", language: "en-US")], active: nil) == 4)
    }
}
