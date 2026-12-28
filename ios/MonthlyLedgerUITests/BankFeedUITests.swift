import XCTest

final class BankFeedUITests: XCTestCase {
    @MainActor func testFirstAndRepeat() {
        let app = XCUIApplication()
        app.launchArguments = ["-FeedFixture"]
        app.launch()
        let fresh = app.buttons["Connect Bank"].waitForExistence(timeout: 3)
        if fresh {
            app.buttons["Connect Bank"].tap()
        } else {
            app.buttons["Statements"].tap()
            app.buttons["Bank sync"].tap()
        }
        app.buttons["Sync All"].tap()
        if fresh {
            XCTAssertTrue(app.buttons["Match to BOQ ••1111"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["Match to BOQ ••2222"].exists)
            app.buttons["Match to BOQ ••1111"].tap()
            app.buttons["Cancel match"].tap()
            app.buttons["Match to BOQ ••1111"].tap()
            app.buttons["Confirm import to BOQ ••1111"].tap()
            XCTAssertTrue(app.staticTexts["Added 1 posted"].waitForExistence(timeout: 5))
        }
        app.buttons["Sync All"].tap()
        XCTAssertTrue(app.staticTexts["Added 0 posted"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        let accounts = app.buttons["Accounts"]
        XCTAssertTrue(accounts.waitForExistence(timeout: 20))
        accounts.tap()
        let totals = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "2 of 2 reconciled")).firstMatch
        XCTAssertTrue(totals.waitForExistence(timeout: 10))
    }
}
