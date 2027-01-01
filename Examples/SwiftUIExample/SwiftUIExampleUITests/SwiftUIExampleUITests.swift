import XCTest

/// Runs the app on its demo data and uses it as a person would. CI also takes the README's
/// screenshots here: each test attaches the screens it reaches.
@MainActor
final class SwiftUIExampleUITests: XCTestCase {

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.appearance = .light
    }

    func testBrowseSearchAndOpenAMovie() {
        let app = launch()
        XCTAssertTrue(card("The Glass Harbor", in: app).waitForExistence(timeout: 20))
        takeScreenshot("movies")

        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("harbor")
        XCTAssertTrue(card("Harbor Street Bakery", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(card("Paper Satellites", in: app).exists)
        takeScreenshot("search")

        card("The Glass Harbor", in: app).tap()
        XCTAssertTrue(app.staticTexts["Overview"].waitForExistence(timeout: 10))
    }

    func testFavoriteAMovie() {
        let app = launch()
        // Once the app is running: set before the launch, it had no effect.
        XCUIDevice.shared.appearance = .dark
        card("The Glass Harbor", in: app).waitAndTap()
        XCTAssertTrue(app.staticTexts["Overview"].waitForExistence(timeout: 10))

        app.buttons["Add to Favorites"].waitAndTap()
        XCTAssertTrue(app.buttons["Remove from Favorites"].waitForExistence(timeout: 5))
        takeScreenshot("detail")

        app.tabBars.buttons["Favorites"].tap()
        XCTAssertTrue(app.navigationBars["Favorites"].waitForExistence(timeout: 5))
        XCTAssertTrue(card("The Glass Harbor", in: app).waitForExistence(timeout: 5))
    }

    func testNoConnectionOffersToTryAgain() {
        let app = launch("-simulateOffline", "YES")

        XCTAssertTrue(app.buttons["Try Again"].waitForExistence(timeout: 20))
        takeScreenshot("offline")
    }

    func testSettingsStartOnDemoData() {
        let app = launch()
        app.tabBars.buttons["Settings"].waitAndTap()

        // This switch is only there for the demo data.
        XCTAssertTrue(app.switches["Simulate No Connection"].waitForExistence(timeout: 5))
        takeScreenshot("settings")
        XCTAssertFalse(app.buttons["Use TMDB"].isEnabled, "there's no token to save yet")
    }

    // MARK: - Helpers

    /// Launches the app with no favorites. Launch arguments override saved settings.
    private func launch(_ arguments: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-favorites", "none"] + arguments
        app.launch()
        return app
    }

    private func card(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func takeScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

private extension XCUIElement {
    @MainActor
    func waitAndTap(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitForExistence(timeout: 20), "\(self) didn't appear", file: file, line: line)
        tap()
    }
}
