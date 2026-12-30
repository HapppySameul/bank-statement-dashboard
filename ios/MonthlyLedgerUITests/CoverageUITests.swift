import XCTest

final class CoverageUITests: XCTestCase {
    @MainActor func testProcessedPDFRetry() {
        let app = XCUIApplication()
        app.launchArguments = ["-CleanupFixture"]
        app.launch()
        let retry = app.buttons["Retry removal"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20))
        let duplicate = app.staticTexts["Identical PDF already imported."]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 15))
        if !retry.isHittable { app.swipeUp() }
        retry.tap()
        XCTAssertTrue(retry.waitForNonExistence(timeout: 5))
        XCTAssertTrue(duplicate.exists)
        XCTAssertTrue(app.staticTexts["Imported"].exists)
    }

    @MainActor func testFirstRunScanHoldings() {
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        app.launch()
        XCTAssertTrue(app.buttons["Open Data Input"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Explore sample"].exists)
        app.buttons["Open Data Input"].tap()
        XCTAssertTrue(app.buttons["Import PDFs"].waitForExistence(timeout: 10))
        let scan = app.buttons["Scan holdings"]
        XCTAssertTrue(scan.exists)
        if !scan.isHittable { app.swipeUp() }
        scan.tap()
        XCTAssertTrue(app.buttons["Choose screenshots"].waitForExistence(timeout: 30))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Scan holdings"].waitForExistence(timeout: 10))
        app.buttons["Overview"].tap()
        XCTAssertTrue(app.buttons["Open Data Input"].waitForExistence(timeout: 10))
    }

    @MainActor func testAccountsGap() {
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture"]
        app.launch()
        XCTAssertTrue(app.buttons["Open Data Input"].waitForExistence(timeout: 10))
        app.buttons["Explore sample"].tap()
        let accounts = app.buttons["Accounts"]
        XCTAssertTrue(accounts.waitForExistence(timeout: 30))
        accounts.tap()
        // Native navigation can finish before WKWebView applies the selected page.
        // Wait for its account card before timing the individual coverage checks.
        let bank = app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Sample bank")).firstMatch
        XCTAssertTrue(bank.waitForExistence(timeout: 60))
        for label in ["2 of 2 reconciled", "Possible gap", "30 Jul", "27 Aug 2026"] {
            let match = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
            XCTAssertTrue(match.waitForExistence(timeout: 8), label)
        }
        let snapshot = XCTAttachment(screenshot: app.screenshot())
        snapshot.name = "Synthetic statement gap"
        snapshot.lifetime = .keepAlways
        add(snapshot)
        if !bank.isHittable { app.swipeUp() }
        XCTAssertTrue(bank.isHittable)
        bank.tap()
        XCTAssertTrue(app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Close ·")).firstMatch.waitForExistence(timeout: 30))
    }
}

extension CoverageUITests {
    @MainActor func testBrokeragePreview() {
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture"]
        app.launch()
        app.buttons["Explore sample"].tap()
        XCTAssertTrue(app.buttons["Wealth"].waitForExistence(timeout: 30))
        app.buttons["Wealth"].tap()
        let web = app.webViews.firstMatch
        func item(_ label: String) -> XCUIElement {
            web.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
        }
        XCTAssertTrue(item("allocation").waitForExistence(timeout: 30))
        XCTAssertFalse(item("Import brokerage snapshot").exists)
        app.buttons["Data Input"].tap()
        app.buttons["Snapshot JSON & allocation settings"].tap()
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

extension CoverageUITests {
    @MainActor func testWealthTimeline() {
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture"]
        app.launch()
        app.buttons["Wealth"].tap()
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.staticTexts["Statement allocation"].waitForExistence(timeout: 30))
        app.buttons["Overview"].tap()
        XCTAssertTrue(app.buttons["Explore sample"].waitForExistence(timeout: 10))
        app.buttons["Explore sample"].tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 30))
        app.buttons["Wealth"].tap()
        let week = web.switches["1W"]
        XCTAssertTrue(week.waitForExistence(timeout: 12))
        for _ in 0..<6 where !week.isHittable { web.swipeUp(velocity: .slow) }
        week.tap()
        func text(_ value: String) -> Bool {
            web.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(text("Only one observation"))
        web.switches["MAX"].tap()
        XCTAssertTrue(text("Tracked balance change"))
    }

    @MainActor func testPhotoReview() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "LedgerOCR-Synthetic",
                          "Use only the isolated simulator seeded with the synthetic IBKR screenshot")
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture"]
        app.launch()
        XCTAssertTrue(app.buttons["Wealth"].waitForExistence(timeout: 30))
        app.buttons["Wealth"].tap()
        app.buttons["Data Input"].tap()
        app.buttons["Scan holdings"].tap()
        app.buttons["Choose screenshots"].tap()
        let picker = app.buttons["Photos"]
        _ = picker.waitForExistence(timeout: 12)
        sleep(4)
        // Isolated iPhone 18 Pro, synthetic screenshot first in the photo grid.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.43)).tap()
        sleep(1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.16)).tap()
        XCTAssertTrue(app.textFields["Account total"].waitForExistence(timeout: 35))
        XCTAssertEqual(app.textFields["Account total"].value as? String, "1234.56")
    }
}

final class BankRecoveryUITests: XCTestCase {
    @MainActor func testRecovery() {
        let app = XCUIApplication()
        app.launchArguments = ["-CleanupFixture"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Imported"].waitForExistence(timeout: 25))
        app.buttons["Done"].tap()
        app.buttons["Data Input"].tap()
        app.buttons["Manage bank statements & backups"].tap()
        let period = app.buttons.matching(NSPredicate(format: "label CONTAINS '1234'")).firstMatch
        XCTAssertTrue(period.waitForExistence(timeout: 5))
        period.tap()
        app.buttons["Remove period"].tap()
        XCTAssertTrue(period.waitForNonExistence(timeout: 5))
        app.buttons["Preview last removal"].tap()
        app.buttons["Restore 1 missing periods"].tap()
        XCTAssertTrue(app.buttons["Manage bank statements & backups"].waitForExistence(timeout: 5))
        app.buttons["Manage bank statements & backups"].tap()
        XCTAssertTrue(period.waitForExistence(timeout: 5))
    }
}
