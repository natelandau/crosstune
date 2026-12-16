import XCTest

/// The App Store screenshots, in the order the site tells its story, and the App Preview.
final class StoreCaptures: CaptureTestCase {
    func test_store_catalog() throws {
        try phoneOnly()
        _ = launchMarketing()
        captureStill()
    }

    func test_store_filters() throws {
        try phoneOnly()
        let app = launchMarketing(["-MarketingFilters", Self.filters])
        shown(app.staticTexts[Self.filteredCount])
        captureStill()
    }

    func test_store_practice() throws {
        try phoneOnly()
        let app = launchMarketing()
        openPractice(app)
        // Reaching 75% scrolls the controls on a short screen, such as the closed iPhone Duo, and
        // a clipped control still counts as hittable, so the frames decide.
        let controls = app.scrollViews.containing(.button, identifier: "Next Loop").firstMatch
        let back = button(app, startingWith: "Back 15")
        if back.frame.minY < controls.frame.minY {
            controls.pressAndDrag(from: CGVector(dx: 0.5, dy: 0.2), to: CGVector(dx: 0.5, dy: 0.9))
            // Until the scroll bar fades.
            Thread.sleep(forTimeInterval: 1.5)
        }
        XCTAssertGreaterThanOrEqual(back.frame.minY, controls.frame.minY, "the transport is in view")
        captureStill()
    }

    func test_store_tuner() throws {
        try phoneOnly()
        let app = launchMarketing()
        openTuner(app)
        captureStill()
    }

    func test_store_record() throws {
        try phoneOnly()
        let app = launchMarketing()
        startRecording(app)
        captureStill()
    }

    func test_store_lists() throws {
        try phoneOnly()
        let app = launchMarketing()
        app.buttons["Lists"].firstMatch.tap()
        shown(row(app, "Saturday session")).tap()
        shown(app.buttons["Play"].firstMatch).tap()
        shown(button(app, startingWith: "Show player"))
        captureStill()
    }

    func test_store_listen() throws {
        try phoneOnly()
        let app = launchMarketing()
        row(app, "Forked Deer").tap()
        shown(button(app, startingWith: "Play Forked Deer (field recording)"))
        captureStill()
    }

    func test_store_folk() throws {
        try phoneOnly()
        let app = launchMarketing()
        app.collectionViews.firstMatch.pressAndDrag(from: CGVector(dx: 0.5, dy: 0.7), to: CGVector(dx: 0.5, dy: 0.4))
        shown(row(app, "Lost Indian")).tap()
        showCrooked(app)
        showDetailsSection(app)
        captureStill()
    }

    func test_store_scans() throws {
        try phoneOnly()
        let app = launchMarketing()
        // Near the leading edge, since the middle of a one-line row is its Scans button.
        reveal(row(app, "Sail Away Ladies"), in: app.collectionViews.firstMatch)
            .coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        shown(sailAwayLoaded(app))
        reveal(tunePage(app).buttons["Open scan 1"].firstMatch, in: tunePage(app)).tap()
        shown(app.staticTexts["1 of 2"])
        captureStill()
    }

    /// The App Preview: the catalog filtered to D, then to the tunes the musician knows, then
    /// one of them played.
    func test_preview_filter() throws {
        try phoneOnly()
        let app = launchMarketing()
        let key = shown(app.buttons["Key: Any"])
        let timeline = CaptureTimeline(name: captureName)
        timeline.start()
        Thread.sleep(forTimeInterval: 1.5)
        timeline.tap(key)
        Thread.sleep(forTimeInterval: 0.6)
        timeline.tap(shown(app.otherElements["Key"].buttons["D"]))
        shown(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'of 17 tunes'")).firstMatch)
        Thread.sleep(forTimeInterval: 2.5)
        timeline.tap(shown(app.buttons["Status: Any"]))
        Thread.sleep(forTimeInterval: 0.6)
        timeline.tap(shown(button(app, startingWith: "Known")))
        Thread.sleep(forTimeInterval: 2.5)
        timeline.tap(shown(row(app, "Backstep Cindy")))
        Thread.sleep(forTimeInterval: 0.8)
        timeline.tap(shown(button(app, startingWith: "Play Saturday session")))
        shown(app.buttons["Pause"])
        Thread.sleep(forTimeInterval: 3)
        timeline.end()
        timeline.attach(to: self)
    }

    func test_store_ipad_tune() throws {
        let app = try launchPad()
        // Below the fold on the open iPhone Duo.
        reveal(
            app.staticTexts["Sail Away Ladies"].firstMatch,
            in: catalogList(app)
        ).tap()
        shown(sailAwayLoaded(app))
        captureStill()
    }

    func test_store_ipad_filters() throws {
        let app = try launchPad(["-MarketingFilters", Self.filters])
        shown(app.staticTexts[Self.filteredCount])
        // iPad rows are plain elements rather than buttons, so they are found by their titles.
        app.staticTexts["Backstep Cindy"].firstMatch.tap()
        shown(button(app, startingWith: "Play Saturday session"))
        captureStill()
    }

    func test_store_ipad_folk() throws {
        let app = try launchPad()
        reveal(
            app.staticTexts["Lost Indian"].firstMatch,
            in: catalogList(app)
        ).tap()
        shown(button(app, startingWith: "Play Lost Indian (field recording)"))
        showDetailsSection(app)
        captureStill()
    }

    func test_store_ipad_listen() throws {
        let app = try launchPad()
        reveal(
            app.staticTexts["Forked Deer"].firstMatch,
            in: catalogList(app)
        ).tap()
        shown(button(app, startingWith: "Play Forked Deer (field recording)"))
        captureStill()
    }

    func test_store_ipad_record() throws {
        let app = try launchPad()
        startRecording(app)
        captureStill()
    }

    func test_store_ipad_practice() throws {
        let app = try launchPad()
        openPractice(app)
        captureStill()
    }

    func test_store_ipad_lists() throws {
        // The Now Playing panel stays closed, so the player bar sits under the list.
        let app = try launchPad(["-nowPlayingPanel", "NO"])
        openDestination(app, "Lists")
        tapRow(app, "Saturday session")
        shown(app.buttons["Play"].firstMatch).tap()
        shown(app.buttons["Pause"].firstMatch)
        // The playing tune's page fills the detail column where there is one.
        let rows = app.staticTexts.matching(identifier: "Backstep Cindy").allElementsBoundByIndex
        if let leftmost = rows.min(by: { $0.frame.minX < $1.frame.minX }), app.windows.firstMatch.frame.width >= 600 {
            leftmost.tap()
            shown(tunePage(app))
        }
        captureStill()
    }

    func test_store_ipad_tuner() throws {
        let app = try launchPad()
        openTuner(app)
        captureStill()
    }

    func test_store_ipad_scans() throws {
        let app = try launchPad()
        reveal(
            app.staticTexts["Sail Away Ladies"].firstMatch,
            in: catalogList(app)
        ).tap()
        shown(sailAwayLoaded(app))
        reveal(tunePage(app).buttons["Open scan 1"].firstMatch, in: tunePage(app)).tap()
        shown(app.staticTexts["1 of 2"])
        captureStill()
    }

    /// The catalog's filters on the filters screen, in the stored form `-MarketingFilters` takes:
    /// the tunes in D with the violin in standard tuning.
    private static let filters = #"{"key":"D","tuning:violin":"Standard (GDAE)"}"#
    /// The catalog's count under `filters`.
    private static let filteredCount = "7 of 17 tunes"

    /// Taps the row titled `title`: a button whose label starts with it where rows are buttons,
    /// else the title's text where rows are plain elements.
    private func tapRow(_ app: XCUIApplication, _ title: String) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        (row.waitForExistence(timeout: 10) ? row : shown(app.staticTexts[title].firstMatch)).tap()
    }

    /// The catalog's list, once its rows have loaded, which takes longer on the open iPhone Duo.
    /// Found by its first row, then named as the first list, since scrolling takes that row away.
    private func catalogList(_ app: XCUIApplication) -> XCUIElement {
        shown(app.collectionViews.containing(.staticText, identifier: "Backstep Cindy").firstMatch)
        return app.collectionViews.firstMatch
    }

    /// Starts a recording from the record control and holds until its live waveform fills the
    /// screen. The marketing shell records from a bundled file, so no microphone is needed.
    private func startRecording(_ app: XCUIApplication) {
        app.buttons["Start a new recording"].firstMatch.tap()
        shown(app.buttons["Stop"])
        Thread.sleep(forTimeInterval: 4)
    }

    /// Scrolls the open tune's page until its Details heading is near the top, so the whole
    /// Details section shows. A slow drag with a hold at the end stops the page where the drag
    /// ends.
    private func showDetailsSection(_ app: XCUIApplication) {
        let page = tunePage(app)
        let heading = reveal(page.staticTexts["Details"].firstMatch, in: page)
        heading.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)),
            withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    /// Plays the With the band recording on its own page at 75% speed, with its loops showing.
    /// The full player plays a recording as recorded, so the speed and loop controls are only
    /// on the recording's page.
    private func openPractice(_ app: XCUIApplication) {
        openDestination(app, "Recordings")
        tapRow(app, "With the band")
        shown(app.buttons["Play"].firstMatch).tap()
        shown(button(app, startingWith: "Speed")).tap()
        shown(app.buttons["75%"]).tap()
        closeToolPanel(app)
        app.buttons["Loops"].tap()
        // The first saved loop, the A part, so a loop is on rather than none.
        shown(app.buttons["Next Loop"]).tap()
    }

    /// Opens a destination from the sidebar, whose destinations are cells, or from the open
    /// iPhone Duo's vertical bar, which has buttons instead.
    private func openDestination(_ app: XCUIApplication, _ title: String) {
        let sidebar = app.cells[title]
        (sidebar.exists ? sidebar : app.buttons[title].firstMatch).tap()
    }

    private func phoneOnly() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "runs on an iPhone simulator")
    }

    /// The catalog and the tune side by side: an iPad in landscape, or the open iPhone Duo,
    /// whose inner display ignores orientation.
    private func launchPad(_ arguments: [String] = []) throws -> XCUIApplication {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        if pad {
            XCUIDevice.shared.orientation = .landscapeLeft
        }
        let app = launchMarketing(arguments)
        try XCTSkipUnless(
            pad || app.windows.firstMatch.frame.width >= 600, "runs on an iPad or the open iPhone Duo simulator")
        return app
    }
}
