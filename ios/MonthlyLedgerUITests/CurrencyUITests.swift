import XCTest

final class CurrencyUITests: XCTestCase {
    @MainActor func testSwitch() {
        let app = XCUIApplication()
        app.launchArguments = ["-GroupedReviewFixture"]
        func open() {
            app.launch()
            app.buttons["Explore sample"].tap()
            XCTAssertTrue(app.buttons["displayCurrency"].waitForExistence(timeout: 20))
        }
        func select(_ code: String) {
            app.buttons["displayCurrency"].tap()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", code)).firstMatch.tap()
        }
        func verify(_ expected: String) {
            let value = app.webViews.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", expected)).firstMatch
            XCTAssertTrue(value.waitForExistence(timeout: 25), "Expected balance " + expected)
        }
        // Grouped fixture starts at AUD 2,000 and spends exactly 493.13.
        // These values use the bundled 2026-12-24 table on a clean simulator.
        open()
        select("USD")
        verify("981.96")
        app.terminate()
        open()
        XCTAssertTrue(app.buttons["displayCurrency"].label.contains("USD"))
        verify("981.96")
        select("JPY")
        verify("159,033")
        select("KRW")
        verify("1,310,679")
        select("AUD")
        verify("1,506.87")
    }
}
