import XCTest

final class CurrencyUITests: XCTestCase {
    @MainActor func testSwitch() {
        let app = XCUIApplication()
        app.launchArguments = ["-GroupedReviewFixture"]
        let picker = app.webViews.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Display currency '")).firstMatch
        func open() {
            app.launch()
            app.buttons["Explore sample"].tap()
            XCTAssertTrue(picker.waitForExistence(timeout: 20))
        }
        func select(_ code: String) {
            picker.tap()
            let option = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", code)).firstMatch
            if !option.isHittable { app.swipeUp() }
            option.tap()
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
        app.buttons["Wealth"].tap()
        let heading = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Same-day balances'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        verify("981.96")
        XCTAssertFalse(app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'USD USD'")).firstMatch.exists)
        app.terminate()
        open()
        XCTAssertTrue(picker.label.contains("USD"))
        verify("981.96")
        select("JPY")
        verify("159,033")
        select("KRW")
        verify("1,310,679")
        select("AUD")
        verify("1,506.87")
    }
}
