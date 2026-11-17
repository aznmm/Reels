#if os(iOS)
import XCTest

/// iPhone click test: taps every tab, card, title page section, menu and Back, saving a screenshot at each step.
/// Simulator only. Run: scripts/phone-click-test.sh  → build/phoneclick/NN-name.png and steps-*.txt
@MainActor
final class PhoneClickTest: XCTestCase {
    let app = XCUIApplication()
    var n = 0
    var log = ""
    var prefix = ""
    lazy var dir: URL = {
        let d = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CLICKTEST_DIR"] ?? NSTemporaryDirectory() + "phoneclick")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    override func setUp() { continueAfterFailure = true }

    func step(_ name: String, wait: TimeInterval = 1.2) {
        Thread.sleep(forTimeInterval: wait)
        n += 1
        log += String(format: "%@ %02d %@ | state=%d\n", prefix, n, name, app.state.rawValue)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: dir.appending(path: String(format: "%@-%02d-%@.png", prefix, n, name)))
        try? log.write(to: dir.appending(path: "steps-\(prefix).txt"), atomically: true, encoding: .utf8)
    }

    func launch(_ tab: String) {
        app.launchArguments = ["-ReelStartTab", tab, "-ReelNoScrobble", "YES"]
        app.launch()
        prefix = tab
        step("launch", wait: 7)
        try? app.debugDescription.write(to: dir.appending(path: "tree-\(tab).txt"), atomically: true, encoding: .utf8)
    }

    func tap(_ e: XCUIElement, _ name: String, wait: TimeInterval = 1.5) {
        guard e.waitForExistence(timeout: 5) else { log += "\(prefix) MISSING \(name)\n"; step("missing-\(name)", wait: 0); return }
        if !e.isHittable { app.swipeUp() }
        e.tap()
        step(name, wait: wait)
    }

    func back() {
        let b = app.navigationBars.buttons.element(boundBy: 0)
        if b.exists { b.tap() } else { app.swipeRight() }
    }

    func testHome() {
        launch("home")
        app.collectionViews.firstMatch.swipeLeft(); step("banner-swipe")
        app.swipeUp(); step("scroll1")
        app.swipeUp(); step("scroll2")
        app.swipeDown(); app.swipeDown(); step("top")
        tap(app.tabBars.buttons["Movies"], "movies-tab", wait: 4)
        tap(app.tabBars.buttons["TV Shows"], "tv-tab", wait: 4)
        tap(app.tabBars.buttons["Settings"], "settings-tab", wait: 2)
        tap(app.tabBars.buttons["Search"], "search-tab", wait: 2)
    }

    func testMovieTitle() {
        launch("movies")
        let card = app.scrollViews.firstMatch.buttons.element(boundBy: 1)
        tap(card, "open-movie", wait: 4)
        app.swipeUp(); step("movie-scroll1")
        app.swipeUp(); step("movie-scroll2")
        app.swipeUp(); step("movie-scroll3")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS ', '")).firstMatch, "open-person", wait: 4)
        app.swipeUp(); step("person-scroll")
        back(); step("back-to-movie", wait: 1.5)
        back(); step("back", wait: 2)
        card.press(forDuration: 1.2); step("context-menu")
        app.tap(); step("menu-dismiss")
    }

    func testShowTitle() {
        launch("tv")
        let card = app.scrollViews.firstMatch.buttons.element(boundBy: 1)
        tap(card, "open-show", wait: 4)
        app.swipeUp(); step("show-scroll1")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Season' OR label == 'Specials'")).firstMatch, "season-menu")
        try? app.debugDescription.write(to: dir.appending(path: "tree-season-menu.txt"), atomically: true, encoding: .utf8)
        let seasons = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Season'")).allElementsBoundByIndex.filter(\.isHittable)
        if let pick = seasons.last { pick.tap() } else { app.tap() }
        step("season-pick", wait: 3)
        app.swipeUp(); step("show-scroll2")
        app.swipeUp(); step("show-scroll3")
        app.swipeUp(); step("show-scroll4")
        back(); step("back", wait: 2)
    }

    func testSearch() {
        launch("search")
        let field = app.searchFields.firstMatch
        tap(field, "field")
        field.typeText("severance")
        step("typed", wait: 4)
        app.keyboards.buttons["search"].firstMatch.tap(); step("submitted", wait: 2)
        let first = app.scrollViews.firstMatch.buttons.firstMatch
        tap(first, "open-result", wait: 4)
        back(); step("back")
    }

    func testSettings() {
        launch("settings")
        app.swipeUp(); step("scroll")
    }

    let sample = "https://download.blender.org/durian/trailer/sintel_trailer-1080p.mp4"

    func tapVideo() { app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap() }

    func testPlayer() {
        // 52 s sample; The Office S2 E1 has its intro marked 0–31 s, so Skip Intro shows at once.
        app.launchArguments = ["-ReelStartTab", "tv", "-ReelAutoPlay", "office", "-ReelNoPlayNext", "YES", "-ReelNoScrobble", "YES",
                               "-ReelTestStream", sample]
        app.launch()
        prefix = "player"
        XCUIDevice.shared.orientation = .landscapeLeft
        step("start", wait: 9)                                  // landscape, Skip Intro bottom right
        tap(app.buttons["Skip Intro"], "skip", wait: 1.5)
        tapVideo(); step("controls-up", wait: 1)
        tap(app.buttons["Pause"], "paused", wait: 1)
        tap(app.buttons["Forward 10 seconds"], "fwd10", wait: 1)
        tap(app.buttons["Back 10 seconds"], "back10", wait: 1)
        app.sliders["Progress"].adjust(toNormalizedSliderPosition: 0.5); step("scrubbed", wait: 1.5)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Subtitles' OR label == 'Audio'")).firstMatch, "tracks-sheet", wait: 1.5)
        app.swipeDown(velocity: .fast); step("sheet-closed", wait: 1.5)
        tap(app.buttons["Play"], "resumed", wait: 1)
        step("auto-hide", wait: 6)                              // controls hide by themselves
        tapVideo(); step("tap-shows", wait: 1)
        XCUIDevice.shared.orientation = .portrait
        tap(app.buttons["Close"], "closed", wait: 2.5)          // back to portrait
    }

    /// The sample is shorter than 90 s, so the Up Next card is up from the start.
    func testPlayNext() {
        app.launchArguments = ["-ReelStartTab", "tv", "-ReelAutoPlay", "office", "-ReelNoScrobble", "YES", "-ReelTestStream", sample]
        app.launch()
        prefix = "playnext"
        XCUIDevice.shared.orientation = .landscapeLeft
        step("card", wait: 5)
        tap(app.buttons["Watch Credits"], "watch-credits", wait: 1.5)   // card gone, still playing
        app.terminate()
        app.launch()
        step("card-again", wait: 5)
        step("countdown-done", wait: 12)                                // next episode starting
        step("next-playing", wait: 8)
        tapVideo()
        XCUIDevice.shared.orientation = .portrait
        tap(app.buttons["Close"], "exit", wait: 2)
    }

    func testChooseSource() {
        app.launchArguments = ["-ReelStartTab", "movies", "-ReelNoPlayNext", "YES", "-ReelNoScrobble", "YES", "-ReelTestStream", sample]
        app.launch()
        prefix = "source"
        step("launch", wait: 7)
        tap(app.scrollViews.firstMatch.buttons.element(boundBy: 1), "title", wait: 4)
        tap(app.buttons["Choose Source"], "list", wait: 6)
        try? app.debugDescription.write(to: dir.appending(path: "tree-source.txt"), atomically: true, encoding: .utf8)
        app.swipeUp(); step("list-scroll")
        tap(app.buttons["Cancel"], "cancel", wait: 2)                  // back on the title page
        tap(app.buttons["Choose Source"], "list-again", wait: 6)
        app.cells.firstMatch.tap(); step("picked", wait: 8)
        tapVideo()
        tap(app.buttons["Close"], "exit", wait: 2)
    }
}
#endif
