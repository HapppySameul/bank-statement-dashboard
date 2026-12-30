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

extension CoverageUITests {
    @MainActor func testInvestmentDashboard() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture"]
        let web = app.webViews.firstMatch
        func start(_ json: String) {
            app.launchEnvironment["SamplePortfolio"] = json
            app.launch()
            app.buttons["Explore sample"].tap()
            XCTAssertTrue(app.buttons["Wealth"].waitForExistence(timeout: 20))
            app.buttons["Wealth"].tap()
        }
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        func check(_ text: String) {
            XCTAssertTrue(web.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.waitForExistence(timeout: 8), text)
        }
        func tap(_ label: String) {
            let item = web.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), label)
            for _ in 0..<8 where !item.isHittable { web.swipeUp(velocity: .slow) }
            item.tap()
        }
        let dates = ["2025-10-31", "2025-11-30", "2025-12-31", "2026-01-31", "2026-02-28",
                     "2026-03-31", "2026-04-30", "2026-05-31", "2026-06-30", "2026-07-31", "2026-08-31"]
        let flat = dates.map { date in
            #"{"date":"\#(date)","nav":100,"flow":0,"QQQ":0,"S&P 500":0,"assets":{"A":0,"B":0}}"#
        }.joined(separator: ",")
        start(#"{"version":1,"source":"Synthetic","as_of":"2026-09-30","fx":{"source":"Example","as_of":"2026-09-30","aud_per_unit":{"AUD":1,"USD":1.5}},"accounts":[{"broker":"North","currency":"AUD","account_value":60,"cash":0,"holdings":[{"symbol":"AAA","series_id":"A","market_value":60,"quantity":2,"sector":"Energy"}]},{"broker":"West","currency":"USD","account_value":40,"cash":0,"holdings":[{"symbol":"BBB","series_id":"B","quantity":1,"market_value":40}]}],"analytics":{"basis":"AUD total return · month-end flows","source":"Example","coverage":"all snapshot accounts","risk_free":0,"realised":3,"unrealised_change":5,"dividends":2,"other":0,"months":[{"date":"2025-09-30","nav":100},\#(flat),{"date":"2026-09-30","nav":120,"flow":10,"QQQ":0.1,"S&P 500":0.05,"assets":{"A":0.1,"B":0.2}}]}}"#)
        check("AUD 120.99")
        capture("Estimate")
        tap("30 days")
        tap("Earlier balance")
        check("2026-09-29 · known sum")
        tap("Later balance")
        tap("North ›")
        check("Native")
        capture("Account")
        web.buttons["Close"].tap()
        check("10.00%")
        tap("Performance & dividends")
        check("Investment gain")
        web.swipeUp(velocity: .slow)
        capture("Performance")
        tap("Portfolio vitals")
        check("Annual volatility")
        check("2.000")
        web.swipeUp(velocity: .slow)
        capture("Vitals")
        tap("Hypothetical · current weights")
        check("15.00%")
        tap("Sector")
        capture("Allocation")
        tap("Energy")
        check("North · AAA")
        web.buttons["Close"].tap()
        tap("BBB · West")
        check("Domicile")
        capture("Position")
        app.terminate()
        start(#"{"periods":[{"coverage_id":1,"account_label":"West","currency":"USD","reconciled":true,"statement_start":"2026-09-01","statement_end":"2026-09-30","closing_value":40}],"holdings":[{"symbol":"BBB","account":"West","units":1,"priceDate":"2026-09-30","statementValue":40,"currency":"USD"}]}"#)
        check("AUD 0.99")
        let missing = web.buttons.matching(NSPredicate(format: "label CONTAINS %@", "USD 40 · FX missing")).firstMatch
        XCTAssertTrue(missing.waitForExistence(timeout: 8))
        for _ in 0..<4 where !missing.isHittable { web.swipeUp(velocity: .slow) }
        capture("Missing FX")
        tap("Open Data Input")
        XCTAssertTrue(app.buttons["Snapshot JSON & allocation settings"].waitForExistence(timeout: 10))
    }
}

extension CoverageUITests {
    @MainActor func testPartialMonthSelection() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PartialFlowFixture"]
        app.launch()
        app.buttons["Explore sample"].tap()
        let web = app.webViews.firstMatch
        let chart = web.descendants(matching: .any)["Monthly cash flow preview"]
        XCTAssertTrue(chart.waitForExistence(timeout: 30))
        for _ in 0..<4 where !chart.isHittable { web.swipeUp(velocity: .slow) }
        func at(_ x: CGFloat) -> XCUICoordinate {
            chart.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5))
        }
        func check(_ text: String) {
            XCTAssertTrue(web.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.waitForExistence(timeout: 5), text)
        }
        at(0.69).tap()
        check("Jul 2026")
        check("Net savings $30.00")
        at(0.69).press(forDuration: 0.15, thenDragTo: at(0.98))
        check("Dec 2026 · Partial")
        check("Recorded net -$20.00")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "December recorded net"
        shot.lifetime = .keepAlways
        add(shot)
        at(0.98).doubleTap()
        check("Savings unavailable")
        check("Recorded net")
        web.buttons["Close"].tap()
        let picker = web.otherElements.matching(NSPredicate(format: "value == %@", "Choose month")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        picker.tap()
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Aug 2026")).firstMatch.tap()
        check("Savings unavailable")
        check("$20.00")
    }
}

extension CoverageUITests {
    @MainActor func testReleaseNavigationAndBalances() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture", "-ledger.displayCurrency", "AUD"]
        app.launch()
        let web = app.webViews.firstMatch
        func tab(_ name: String) {
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 15))
            app.buttons[name].tap()
        }
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        func bank(_ context: String) {
            let card = web.buttons.matching(NSPredicate(format:
                "label CONTAINS 'Sample bank' AND label CONTAINS '0.99' AND label CONTAINS '29 Sep' AND label CONTAINS '2026' AND label CONTAINS %@", context)).firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 15), context)
        }
        tab("Explore sample")
        bank("Closing balance")
        let period = web.otherElements.matching(NSPredicate(format: "value == 'All dates'")).firstMatch
        XCTAssertTrue(period.waitForExistence(timeout: 8))
        period.tap()
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Year to date'")).firstMatch.tap()
        let changed = web.otherElements.matching(NSPredicate(format: "value == 'Year to date'")).firstMatch
        XCTAssertTrue(changed.waitForExistence(timeout: 5))
        changed.tap()
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'All dates'")).firstMatch.tap()
        bank("Closing balance")
        tab("Accounts")
        bank("Transactions")
        capture("Account after date changes")
        tab("Wealth")
        let source = web.buttons.matching(NSPredicate(format: "label CONTAINS 'Sample bank' AND label CONTAINS '0.99' AND label CONTAINS '2026-09-29'")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        capture("Known total")
        tab("Data Input")
        XCTAssertTrue(app.buttons["Snapshot JSON & allocation settings"].waitForExistence(timeout: 8))
        tab("Settings")
        XCTAssertTrue(app.buttons["Exit sample"].waitForExistence(timeout: 8))
        capture("Settings")
        tab("Overview")
        bank("Closing balance")
    }
}
