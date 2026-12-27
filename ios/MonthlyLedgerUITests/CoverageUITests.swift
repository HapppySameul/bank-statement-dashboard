import XCTest

final class CoverageUITests: XCTestCase {
    @MainActor func testAccountsGap() {
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture"]
        app.launch()
        app.buttons["Explore sample"].tap()
        let accounts = app.buttons["Accounts"]
        XCTAssertTrue(accounts.waitForExistence(timeout: 30))
        accounts.tap()
        for label in ["2 of 2 reconciled", "Possible gap", "30 Jul", "27 Aug 2026"] {
            let match = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
            XCTAssertTrue(match.waitForExistence(timeout: 8), label)
        }
    }
}
