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

extension CoverageUITests {
    @MainActor func testBrokeragePreview() {
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture"]
        app.launch()
        app.buttons["Explore sample"].tap()
        XCTAssertTrue(app.buttons["Accounts"].waitForExistence(timeout: 30))
        app.buttons["Accounts"].tap()
        let web = app.webViews.firstMatch
        func item(_ label: String) -> XCUIElement {
            web.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
        }
        let button = item("Import brokerage snapshot")
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        for _ in 0..<8 where !button.isHittable { web.swipeUp() }
        button.tap()
        let field = web.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(#"{"version":1,"as_of":"2026-01-01","source":"Test","fx":{"source":"Test","as_of":"2026-01-01","aud_per_unit":{"AUD":1}},"accounts":[{"broker":"Sample","currency":"AUD","account_value":123}]}"#)
        web.buttons["Preview snapshot"].tap()
        XCTAssertTrue(item("AUD 123.00").waitForExistence(timeout: 5))
    }
}
