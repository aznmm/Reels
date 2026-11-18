#if os(tvOS)
import XCTest

/// Full click test: walks every tab, row, card, menu and Back path with the Siri Remote and saves a
/// screenshot plus the focused element at each step. Simulator only (never run on the TV: it would
/// install a test-runner app and use a sideload slot).
/// Run: scripts/click-test.sh  → build/clicktest/NN-name.png and build/clicktest/steps.txt
@MainActor
final class ClickTest: XCTestCase {
    let app = XCUIApplication()
    let remote = XCUIRemote.shared
    var n = 0
    var log = ""
    lazy var dir: URL = {
        let d = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CLICKTEST_DIR"] ?? NSTemporaryDirectory() + "clicktest")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    override func setUp() { continueAfterFailure = true }

    func focused() -> String {
        let e = app.descendants(matching: .any).element(matching: NSPredicate(format: "hasFocus == true"))
        guard e.exists else { return "(nothing focused)" }
        let label = e.label.isEmpty ? e.identifier : e.label
        return "\(e.elementType.rawValue):\(label.isEmpty ? "(no label)" : label)"
    }

    func step(_ name: String, shot: Bool = true, wait: TimeInterval = 1.2) {
        Thread.sleep(forTimeInterval: wait)
        n += 1
        let line = String(format: "%@ %02d %@ | focus=%@ | state=%d", prefix, n, name, focused(), app.state.rawValue)
        log += line + "\n"
        if shot {
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try? png.write(to: dir.appending(path: String(format: "%@-%02d-%@.png", prefix, n, name)))
        }
        try? log.write(to: dir.appending(path: "steps-\(prefix).txt"), atomically: true, encoding: .utf8)
    }

    func press(_ b: XCUIRemote.Button, _ times: Int = 1) { for _ in 0..<times { remote.press(b); Thread.sleep(forTimeInterval: 0.35) } }

    func launch(_ tab: String) {
        app.launchArguments = ["-ReelStartTab", tab]
        app.launch()
        prefix = tab
        step("launch", wait: 7)
    }
    var prefix = ""

    func testHome() {
        launch("home")
        press(.right, 2); step("banner-right2")
        press(.left, 2)
        for i in 1...8 { press(.down); step("down\(i)", shot: i % 2 == 1) }
        press(.right, 6); step("row-right6")
        press(.up, 3); step("up3")
        press(.up, 12); step("top")
        press(.up); step("above-top")              // should reach the tab bar
        press(.menu); step("menu-from-tabbar", wait: 2)
    }

    /// Down into a row lands on its first card; Up keeps the spot tvOS picks.
    func testRowEntry() {
        launch("home")
        press(.down, 2); step("row-first")
        press(.right, 4); step("row-right4")
        press(.down); step("down-lands-first")
        press(.right, 3); step("next-right3")
        press(.up); step("up-keeps-spot")
        press(.down); step("down-again-first")
        press(.up, 2); press(.right, 2); step("banner-right2")
        press(.down); step("banner-down-first")
    }

    /// Apple TV, Netflix, Paramount+, HBO Max and Prime Video rows on Movies and TV Shows.
    func testStreamingRows() {
        launch("movies")
        press(.down, 4); step("movies-apple-tv")
        press(.down, 2); step("movies-paramount")
        press(.down, 2); step("movies-prime")
        launch("tv")
        press(.down, 5); step("tv-apple-tv")
        press(.down, 3); step("tv-hbo")
    }

    func testMovieTitle() {
        launch("movies")
        press(.down, 2); step("row1")
        press(.select); step("title", wait: 3)
        for i in 1...4 { press(.down); step("down\(i)") }
        press(.right); step("right")
        press(.up, 4); step("back-up")
        press(.select); step("play", wait: 8)       // no Real-Debrid in the simulator: must explain, not hang
        press(.menu); step("play-back", wait: 2)
        press(.menu); step("title-back", wait: 2)
        remote.press(.select, forDuration: 1.6); step("longpress", wait: 1)
        press(.down); step("longpress-down")
        press(.down); step("longpress-down2")
        press(.menu); step("longpress-closed")
        for i in 1...6 { press(.down); step("hub-down\(i)", shot: i % 3 == 0) }
    }

    /// Apple TV-style title page: More Like This, Cast & Crew (opens a person page), Information.
    func testTitleExtras() {
        launch("movies")
        press(.down, 2); step("row1")
        press(.select); step("title", wait: 4)
        press(.down); step("related")
        press(.right, 2); step("related-right2")
        press(.down); step("cast")
        press(.right); step("cast-right")
        press(.down); step("info")
        press(.down); step("below-info")
        press(.up); step("info-up")
        press(.select); step("person", wait: 4)
        press(.down); step("person-poster")
        press(.select); step("person-title", wait: 4)
        press(.menu); step("back-to-person", wait: 2)
        press(.menu); step("back-to-title", wait: 2)
        press(.up, 6); step("title-top")
        press(.down); step("related-again")
        press(.select); step("related-title", wait: 4)
        press(.menu); step("related-back", wait: 2)
        press(.menu); step("title-back", wait: 2)
    }

    func testShowTitle() {
        launch("tv")
        press(.down, 2); step("row1")
        press(.select); step("show", wait: 3)
        for i in 1...2 { press(.down); step("down\(i)") }   // seasons, then the episode row
        press(.right, 3); step("episodes-right3")
        press(.down); step("related-first")
        press(.down); step("cast")
        press(.down); step("info")
        press(.up, 3); step("episodes-again")
        remote.press(.select, forDuration: 1.5); step("episode-hold-menu")
        press(.menu); step("menu-closed")
        press(.up, 10); step("back-top")
        press(.menu); step("back", wait: 2)
    }

    func testSearch() {
        launch("search")
        let field = app.searchFields.firstMatch
        if field.waitForExistence(timeout: 3) { field.typeText("the office"); step("typed", wait: 3) } else { step("no-field") }
        press(.down, 3); step("results-down3")
        press(.select); step("open-result", wait: 3)
        press(.menu); step("result-back", wait: 2)
        remote.press(.select, forDuration: 1.6); step("longpress", wait: 1)
        press(.menu); step("longpress-closed")
    }

    func testSettings() {
        launch("settings")
        for i in 1...6 { press(.down); step("down\(i)", shot: i % 2 == 0) }
        press(.up, 8); step("top")
        press(.select); step("rd-signin", wait: 4)
        press(.select); step("rd-cancel", wait: 2)
        press(.down); press(.select); step("trakt-signin", wait: 4)
        press(.menu); step("trakt-back", wait: 2)
    }

    /// Hold right / left / centre: fast forward or rewind until Play/Pause or a click.
    func testScan() {
        app.launchArguments = ["-ReelStartTab", "tv", "-ReelAutoPlay", "office", "-ReelNoPlayNext", "YES",
                               "-ReelTestStream", "https://archive.org/download/BigBuckBunny_124/Content/big_buck_bunny_720p_surround.mp4"]
        app.launch()
        prefix = "scan"
        step("start", wait: 14)
        remote.press(.select, forDuration: 1); step("hold-centre-first", wait: 0.8)
        press(.select); step("click-plays-first", wait: 2)
        remote.press(.right, forDuration: 1); step("hold-right-4x", wait: 0.8)
        press(.right); step("right-8x", wait: 0.8)
        press(.select); step("click-plays", wait: 2)
        remote.press(.left, forDuration: 1); step("hold-left-rewind", wait: 1)
        press(.playPause); step("playpause-plays", wait: 2)
        remote.press(.select, forDuration: 1); step("hold-centre-4x", wait: 0.8)
        press(.select); step("click-plays-again", wait: 2)
        press(.menu); step("exit", wait: 2)
    }

    func testPlayer() {
        // 52 s 1080p sample. Intro for The Office S2 E1 is marked 0–31 s, so Skip Intro shows at once.
        app.launchArguments = ["-ReelStartTab", "tv", "-ReelAutoPlay", "office", "-ReelNoPlayNext", "YES",
                               "-ReelTestStream", "https://download.blender.org/durian/trailer/sintel_trailer-1080p.mp4"]
        app.launch()
        prefix = "player"
        step("start", wait: 9)                       // Skip Intro card expected bottom-right
        press(.select); step("select-skip", wait: 1.5) // skips to 0:31
        press(.playPause); step("paused", wait: 1.5) // pause glyph + bar
        press(.right); step("right+10", wait: 1)     // nothing else on screen: +10 s
        press(.up); step("up-controls", wait: 1.5)   // controls, focus on Play/Pause (no subtitles panel)
        press(.left); step("focus-back10")
        press(.select); step("back10-pressed")
        press(.right, 2); step("focus-forward10")
        press(.right); step("focus-subtitles")
        press(.select); step("subtitles-panel", wait: 1.5)
        press(.menu); step("subtitles-closed", wait: 1.5) // focus back on the Subtitles button
        press(.up); step("focus-bar")
        press(.right); step("bar+10")
        press(.down); step("bar-down")
        press(.down); step("more-tabs", wait: 1.5)   // Episodes / Info under the controls
        press(.right); step("info-tab", wait: 1.5)
        press(.left); step("episodes-tab", wait: 1.5)
        press(.down); step("episodes-row", wait: 2)  // focus on the episode that's playing
        press(.right); step("episodes-right")
        press(.menu); step("more-back", wait: 1.5)   // back to the controls
        press(.menu); step("controls-hidden", wait: 1.5)
        press(.down); step("down-controls", wait: 1.5)
        press(.playPause); step("resumed", wait: 1)
        step("auto-hide", wait: 7)                   // controls hide by themselves while playing
        step("ended", wait: 24)                      // player should close itself at the end
        press(.menu); step("menu1", wait: 2)
    }

    /// The 52 s sample is shorter than 90 s, so the Play Next card is up from the start.
    func testPlayNext() {
        let args = ["-ReelStartTab", "tv", "-ReelAutoPlay", "office",
                    "-ReelTestStream", "https://download.blender.org/durian/trailer/sintel_trailer-1080p.mp4"]
        app.launchArguments = args
        app.launch()
        prefix = "playnext"
        step("card", wait: 4)                                   // Watch Credits | Next Episode, focus on Next Episode
        press(.left); step("watch-credits-focus", wait: 0.6)
        press(.right); step("next-episode-focus", wait: 0.6)    // (the 10 s countdown is running)
        press(.menu); step("back-dismisses-card", wait: 1.5)   // still playing, card gone
        press(.menu); step("back-exits", wait: 2)
        app.terminate()
        app.launchArguments = args
        app.launch()
        step("card-again", wait: 6)
        step("countdown-done", wait: 12)                       // next episode should be starting
        step("next-playing", wait: 8)
        press(.menu); step("exit", wait: 2)
    }

    func testChooseSource() {
        app.launchArguments = ["-ReelStartTab", "movies", "-ReelNoPlayNext", "YES",
                               "-ReelTestStream", "https://download.blender.org/durian/trailer/sintel_trailer-1080p.mp4"]
        app.launch()
        prefix = "source"
        step("launch", wait: 7)
        press(.down, 2); press(.select); step("title", wait: 3)
        press(.right); step("on-choose-source")
        press(.select); step("list", wait: 6)
        press(.down, 2); step("list-down2")
        press(.menu); step("list-back", wait: 2)            // back to the title page
        press(.select); step("list-again", wait: 5)
        press(.select); step("picked-playing", wait: 8)     // swaps to the player
        press(.menu); step("player-back", wait: 2)
        press(.menu); step("exit", wait: 2)
    }
}
#endif
