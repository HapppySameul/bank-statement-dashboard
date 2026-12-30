import XCTest

final class ScanDraftUITests: XCTestCase {
    @MainActor private func open(_ state: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture", "-ScanDraft" + state]
        app.launch()
        app.buttons["Data Input"].tap()
        XCTAssertTrue(app.buttons["Scan holdings"].waitForExistence(timeout: 12))
        app.buttons["Scan holdings"].tap()
        XCTAssertTrue(app.buttons["AI help with this scan"].waitForExistence(timeout: 30))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = state
        shot.lifetime = .keepAlways
        add(shot)
        return app
    }

    @MainActor func testEmpty() {
        let app = open("Empty")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'unresolved'")).firstMatch.exists)
    }

    @MainActor func testPartialAI() {
        let app = open("Partial")
        app.buttons["AI help with this scan"].tap()
        let field = app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(#"Result {"version":1,"total":"100.00"}"#)
        app.buttons["Fill missing fields"].tap()
        XCTAssertTrue(app.textFields["Account total"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.textFields["Account total"].value as? String, "100.00")
    }

    @MainActor func testFullPreview() {
        let app = open("Full")
        let check = app.switches["I checked this account, currency and date"]
        for _ in 0..<4 {
            if check.waitForExistence(timeout: 3) && check.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(check.waitForExistence(timeout: 15))
        XCTAssertTrue(check.isHittable)
        check.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(check.value as? String, "1")
        app.buttons["Preview"].tap()
        XCTAssertTrue(app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'AUD 100.00'")).firstMatch.waitForExistence(timeout: 60))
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
