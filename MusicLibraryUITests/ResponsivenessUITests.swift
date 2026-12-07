import XCTest

/// Drives the app the way people do (quickly), on a large demo library, and
/// fails if it ever stops responding (e.g. leaving a composer page quickly). Run by the "Stress Test" workflow, which
/// also samples the app's threads if it hangs.
final class ResponsivenessUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments += ["-demoLibrary", "YES", "-demoCopies", "40"]
        app.launch()
    }

    /// Browse By > Composers: open a composer and leave again straight away,
    /// over and over, then check the app still answers.
    func testOpeningAndLeavingComposersQuickly() {
        let composers = app.collectionViews.buttons["Composers"].firstMatch
        XCTAssertTrue(composers.waitForExistence(timeout: 30), "Sidebar didn't appear")
        composers.tap()

        let list = app.collectionViews["browseList"]
        XCTAssertTrue(list.waitForExistence(timeout: 15), "Composer list didn't appear")

        for round in 0..<40 {
            let rows = list.buttons
            let count = rows.count
            XCTAssertGreaterThan(count, 0)
            rows.element(boundBy: round % min(count, 12)).tap()
            // Leave at once, or after a moment, as a person might.
            if round % 3 == 1 { usleep(300_000) }
            let back = app.navigationBars.buttons["Composers"].firstMatch
            if back.waitForExistence(timeout: 5) { back.tap() }
            XCTAssertTrue(list.waitForExistence(timeout: 10), "App stopped responding on round \(round)")
        }

        // Also open one and scroll its scores.
        list.buttons.element(boundBy: 0).tap()
        app.swipeUp()
        app.swipeDown()
        let back = app.navigationBars.buttons["Composers"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10), "App stopped responding after scrolling")
        back.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 10))
    }

    /// Switching quickly between sidebar sections.
    func testSwitchingSidebarSectionsQuickly() {
        let sidebar = app.collectionViews.firstMatch
        XCTAssertTrue(sidebar.waitForExistence(timeout: 30))
        let names = ["All Scores", "Composers", "Genres", "Collections", "Settings", "Composers", "All Scores"]
        for round in 0..<6 {
            for name in names {
                let item = app.collectionViews.buttons[name].firstMatch
                if item.waitForExistence(timeout: 5) { item.tap() }
            }
            XCTAssertTrue(app.collectionViews.buttons["All Scores"].firstMatch.waitForExistence(timeout: 10),
                          "App stopped responding on round \(round)")
        }
    }
}
