import XCTest

final class BrokerageUITests: XCTestCase {
    @MainActor func testStatementPreview() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ManualFixture", "-BrokerCSVFixture"]
        app.launchEnvironment["ManualFixtureID"] = UUID().uuidString
        app.launch()
        let input = app.buttons["Data Input"]
        let button = app.buttons["Import brokerage statement"]
        func open() {
            XCTAssertTrue(button.waitForExistence(timeout: 8))
            button.tap()
        }
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        XCTAssertTrue(app.buttons["Add holding"].exists)
        XCTAssertFalse(app.buttons["Scan holdings"].exists)
        XCTAssertFalse(app.buttons["USD Exchange Rates"].exists)
        open()
        let preview = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '90.50' AND label CONTAINS '40.25' AND label CONTAINS 'VOO'")).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        app.buttons["Cancel"].tap()
        app.buttons["Done"].tap()
        open()
        let save = app.buttons["Save statement"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        save.tap()
        XCTAssertTrue(app.staticTexts["Imported"].firstMatch.waitForExistence(timeout: 8))
        app.buttons["Done"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        open()
        XCTAssertTrue(app.staticTexts["Identical statement already imported."].waitForExistence(timeout: 8))
        XCTAssertFalse(save.exists)
        app.buttons["Done"].tap()
        app.buttons["Wealth"].tap()
        XCTAssertTrue(app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS 'VOO'")).firstMatch.waitForExistence(timeout: 30))
    }

    @MainActor func testOverviewOrder() {
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture"]
        app.launch()
        app.buttons["Explore sample"].tap()
        let web = app.webViews.firstMatch
        let accounts = web.staticTexts["My accounts"].firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 30))
        let spending = web.staticTexts["Spending"].firstMatch
        XCTAssertTrue(spending.exists)
        XCTAssertLessThan(accounts.frame.minY, spending.frame.minY)
        XCTAssertLessThan(spending.frame.minY - accounts.frame.minY, app.frame.height)
    }
}
