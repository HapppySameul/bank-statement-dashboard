import XCTest

final class CoverageUITests: XCTestCase {
    @MainActor private func freshLedger() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ManualFixture", "-WelcomeFixture", "-ledger.displayCurrency", "AUD"]
        app.launchEnvironment["ManualFixtureID"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor func testWelcomeSkip() {
        let app = freshLedger()
        XCTAssertTrue(app.staticTexts["Welcome to Monthly Ledger"].waitForExistence(timeout: 6))
        app.buttons["Import statements"].tap()
        XCTAssertTrue(app.buttons["Import folder"].waitForExistence(timeout: 4))
        app.buttons["Import PDFs"].tap()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 6))
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Skip"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.buttons["Open Data Input"].waitForExistence(timeout: 4))
        app.terminate()
        app.launch()
        XCTAssertFalse(app.buttons["Skip"].exists)
        app.buttons["Import statements"].tap()
        XCTAssertTrue(app.buttons["Import PDFs"].waitForExistence(timeout: 4))
        app.buttons["Import folder"].tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Settings"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.buttons["Settings"].tap()
        app.buttons["Welcome guide"].tap()
        app.buttons["Try sample data"].tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 12))
        app.buttons["Settings"].tap()
        app.buttons["Exit sample"].tap()
        XCTAssertTrue(app.buttons["Open Data Input"].waitForExistence(timeout: 6))
    }

    @MainActor func testWelcomeExistingLedger() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ManualFixture", "-WelcomeFixture", "-PortableSeed"]
        app.launchEnvironment["ManualFixtureID"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Skip"].exists)
        app.buttons["Settings"].tap()
        app.buttons["Welcome guide"].tap()
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 12))
    }

    @MainActor func testWelcomeImport() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-CleanupFixture", "-WelcomeFixture", "-ledger.displayCurrency", "AUD"]
        app.launchEnvironment["ManualFixtureID"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.staticTexts["Identical PDF already imported."].waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["import.count.Accounts"].label, "1")
        XCTAssertEqual(app.staticTexts["import.count.Statements"].label, "1")
        XCTAssertEqual(app.staticTexts["import.count.Transactions"].label, "3")
        app.buttons["View Overview"].tap()
        let balance = app.webViews.firstMatch.buttons.matching(NSPredicate(format: "label CONTAINS '1,565.00' AND label CONTAINS 'BOQ'")).firstMatch
        XCTAssertTrue(balance.waitForExistence(timeout: 12))
        app.terminate()
        app.launch()
        XCTAssertTrue(balance.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["Skip"].exists)
    }

    @MainActor func testOrangeEverydayImport() {
        checkImport("-OrangeEverydayFixture")
    }

    @MainActor func testShiftedImport() {
        checkImport("-ShiftedFixture")
    }

    @MainActor private func checkImport(_ fixture: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-CleanupFixture", fixture]
        app.launch()
        XCTAssertTrue(app.staticTexts["Identical PDF already imported."].waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["import.count.Imported"].label, "1")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "ING ••6789")).firstMatch.exists)
    }

    @MainActor func testUncertainImport() {
        let app = XCUIApplication()
        app.launchArguments = ["-CleanupFixture", "-AmbiguousFixture", "-WelcomeFixture"]
        app.launch()
        let message = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "signed amount and balance per row on page 2")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 25))
        app.buttons["Retry"].firstMatch.tap()
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["import.count.Imported"].label, "0")
        XCTAssertFalse(app.buttons["View Overview"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 5))
    }

    @MainActor func testScannedImport() {
        let app = XCUIApplication()
        app.launchArguments = ["-CleanupFixture", "-ScanFixture"]
        app.launch()
        let review = app.buttons["Review PDF"].firstMatch
        guard review.waitForExistence(timeout: 25) else { return XCTFail("Scan did not reach PDF review") }
        XCTAssertEqual(app.staticTexts["import.count.Imported"].label, "0")
        XCTAssertTrue(review.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        review.tap()
        guard app.buttons["Leave pending"].waitForExistence(timeout: 10) else { return XCTFail("Missing scan comparison") }
        XCTAssertTrue(app.secureTextFields["Account number from page 1"].exists)
        XCTAssertFalse(app.buttons["Confirm and import"].isEnabled)
        app.buttons["Leave pending"].tap()
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["import.count.Imported"].label, "0")
    }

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

    @MainActor func testFirstRunPortfolio() {
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        app.launch()
        XCTAssertTrue(app.buttons["Open Data Input"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Explore sample"].exists)
        app.buttons["Open Data Input"].tap()
        XCTAssertTrue(app.buttons["Import PDFs"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Scan holdings"].exists)
        XCTAssertFalse(app.buttons["Import Desktop Dashboard"].exists)
        let add = app.buttons["Add holding"]
        for _ in 0..<4 where !add.isHittable { app.swipeUp() }
        add.tap()
        XCTAssertTrue(app.textFields["Ticker or name"].waitForExistence(timeout: 10))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Import brokerage statement"].waitForExistence(timeout: 10))
        app.buttons["Overview"].tap()
        XCTAssertTrue(app.buttons["Open Data Input"].waitForExistence(timeout: 10))
    }

    @MainActor func testStaggeredCloses() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-StaggeredFixture", "-ledger.displayCurrency", "AUD"]
        app.launch()
        app.buttons["Explore sample"].tap()
        let web = app.webViews.firstMatch
        func contains(_ text: String) {
            XCTAssertTrue(web.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text))
                .firstMatch.waitForExistence(timeout: 20), text)
        }
        contains("Mixed dates")
        contains("600.00")
        let link = web.links.matching(NSPredicate(format: "label CONTAINS '2 of 3 accounts'")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 6))
        link.tap()
        contains("1 imported")
        contains("100.00")
        contains("200.00")
        contains("300.00")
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
    @MainActor func testManualHolding() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ManualFixture"]
        app.launchEnvironment["ManualFixtureID"] = UUID().uuidString
        app.launch()
        app.buttons["Data Input"].tap()
        let add = app.buttons["Add holding"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        func enter(_ field: String, _ value: String) {
            let input = app.textFields[field]
            XCTAssertTrue(input.waitForExistence(timeout: 5))
            input.tap()
            input.typeText(value)
        }
        enter("Ticker or name", "Vanguard")
        app.buttons.matching(NSPredicate(format:"label CONTAINS 'VOO'")).firstMatch.tap()
        enter("Broker", "Synthetic")
        enter("Units", "3")
        enter("Purchase price", "25")
        let review = app.buttons["Review holding"]
        if !review.isHittable { app.swipeUp() }
        review.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'USD 75'")).firstMatch.waitForExistence(timeout: 5))
        app.buttons["Save holding"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        app.buttons["Wealth"].tap()
        let holding = app.webViews.buttons.matching(NSPredicate(format:"label CONTAINS 'VOO'")).firstMatch
        XCTAssertTrue(holding.waitForExistence(timeout: 25))
        XCTAssertTrue(holding.label.contains("Quote unavailable"))
        holding.tap()
        XCTAssertTrue(app.webViews.staticTexts["USD 75"].waitForExistence(timeout: 5))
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
    // Only the two synthetic portfolio journeys call this. Take the image first
    // because a stalled accessibility service can block even a single snapshot.
    @MainActor private func recordPortfolioState(_ stage: String) {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        print("Portfolio diagnostic: \(stage), app state \(app.state.rawValue)")
        guard app.state == .runningForeground else { return }
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = stage
        image.lifetime = .keepAlways
        add(image)
        do {
            let root = try app.snapshot()
            var lines: [String] = []
            func visit(_ node: XCUIElementSnapshot) {
                let value = String(describing: node.value ?? "")
                let fields = "id=\(node.identifier) label=\(node.label) value=\(value)"
                if node.elementType == .webView || fields.contains("Timeframe") ||
                    fields.contains("All dates") || fields.contains("Year to date") ||
                    fields.contains("Display currency") || fields.contains("Sample bank") {
                    lines.append("\(node.elementType) \(node.frame) \(fields.prefix(220))")
                }
                node.children.forEach(visit)
            }
            visit(root)
            let text = lines.isEmpty ? "No matching WebView or controls" : lines.joined(separator: "\n")
            print(text)
            let report = XCTAttachment(string: text)
            report.name = stage + " accessibility"
            report.lifetime = .keepAlways
            add(report)
        } catch { print("Portfolio snapshot unavailable: \(error)") }
        #endif
    }

    // The tab bar and WKWebView exist while Plotly and the sample portfolio are
    // still loading. Synchronize on report content, including after Settings.
    @MainActor private func waitForPortfolioOverview(_ web: XCUIElement, currency: String? = nil,
                                                     line: UInt = #line) {
        let card = web.buttons.matching(NSPredicate(format:
            "label CONTAINS 'Sample bank' AND label CONTAINS 'Closing balance'")).firstMatch
        let rendered = card.waitForExistence(timeout: 60)
        if !rendered { recordPortfolioState("Missing sample Overview") }
        XCTAssertTrue(rendered, "Sample Overview did not render", line: line)
        if let currency {
            XCTAssertTrue(web.buttons["Display currency \(currency)"].firstMatch.waitForExistence(timeout: 30),
                          "Overview did not apply \(currency)", line: line)
        }
    }

    @MainActor private func waitForWealth(_ web: XCUIElement, line: UInt = #line) {
        let heading = web.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Same-day balances'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 60), "Wealth did not render", line: line)
    }

    @MainActor func testInvestmentDashboard() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture", "-ledger.displayCurrency", "AUD"]
        let web = app.webViews.firstMatch
        func start(_ json: String) {
            app.launchEnvironment["SamplePortfolio"] = json
            app.launch()
            app.buttons["Explore sample"].tap()
            waitForPortfolioOverview(web, currency: "AUD")
            XCTAssertTrue(app.buttons["Wealth"].waitForExistence(timeout: 20))
            app.buttons["Wealth"].tap()
            waitForWealth(web)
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
        check("Latest known estimate")
        check("AUD 120.99")
        capture("Estimate")
        tap("30 days")
        tap("Earlier balance")
        check("2026-09-29 · known sum")
        tap("Later balance")
        check("2026-09-30 · known sum")
        let broker = web.buttons.matching(NSPredicate(format: "label BEGINSWITH 'North ›'")).firstMatch
        XCTAssertTrue(broker.waitForExistence(timeout: 8))
        for _ in 0..<4 where !broker.isHittable { web.swipeUp(velocity: .slow) }
        XCTAssertTrue(broker.isHittable)
        // The date control recreates the rows. Tap the visible row without resolving
        // the old multiline accessibility label again during event dispatch.
        let point = broker.frame.intersection(web.frame)
        XCTAssertFalse(point.isEmpty)
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.midX, dy: point.midY)).tap()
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
        XCTAssertTrue(app.buttons["Income statement"].waitForExistence(timeout: 10))
    }
}

extension CoverageUITests {
    @MainActor func testOverviewChoices() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PartialFlowFixture", "-ledger.displayCurrency", "AUD"]
        app.launch()
        app.buttons["Explore sample"].tap()
        let web = app.webViews.firstMatch
        func tap(_ prefix: String) {
            let item = web.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10), prefix)
            item.tap()
        }
        tap("Filters")
        tap("Accounts · All")
        tap("Clear all")
        tap("Apply")
        tap("Accounts · None")
        tap("First")
        tap("Second")
        tap("Apply")
        tap("Categories · All")
        tap("Clear all")
        tap("Apply")
        XCTAssertTrue(web.buttons["$931.00"].exists)
        tap("Categories · None")
        tap("Select all")
        tap("Apply")
        tap("Accounts · 2 of 3")
        tap("Select all")
        tap("Apply")
        tap("Accounts · All")
        tap("Cancel")
        tap("Accounts · All")
        tap("Third")
        tap("Apply")
        tap("Categories · All")
        tap("Clear all")
        tap("Cafes & Drinks")
        tap("Groceries")
        tap("Apply")
        tap("Filters")
        XCTAssertTrue(web.buttons["$931.00"].exists)
        let chart = web.descendants(matching: .any)["Monthly cash flow preview"]
        if !chart.isHittable { web.swipeUp(velocity: .slow) }
        let july = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.69, dy: 0.5))
        let december = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
        func check(_ text: String) {
            XCTAssertTrue(web.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.waitForExistence(timeout: 5), text)
        }
        july.tap()
        check("Filtered net -$70.00")
        july.press(forDuration: 0.15, thenDragTo: december)
        check("Recorded net -$120.00")
        december.doubleTap()
        check("Savings unavailable")
        let purchase = web.buttons.matching(NSPredicate(format:
            "label CONTAINS 'Woolworths' AND label CONTAINS '120.00' AND label CONTAINS 'Groceries'")).firstMatch
        XCTAssertTrue(purchase.waitForExistence(timeout: 5))
        XCTAssertFalse(web.buttons.matching(NSPredicate(format: "label CONTAINS 'Salary'")).firstMatch.exists)
        web.buttons["Close"].tap()
        XCTAssertTrue(web.buttons["$931.00"].waitForExistence(timeout: 5))
    }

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
        let net = web.buttons.matching(NSPredicate(format:
            "label CONTAINS[c] 'Recorded net' AND label CONTAINS '-$70.00' AND label CONTAINS[c] 'Partial'")).firstMatch
        XCTAssertTrue(net.waitForExistence(timeout: 5))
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
        web.buttons["Close"].tap()
        for _ in 0..<4 where !net.isHittable { web.swipeUp(velocity: .slow) }
        XCTAssertTrue(net.isHittable)
        let summary = XCTAttachment(screenshot: app.screenshot())
        summary.name = "Partial recorded net"
        summary.lifetime = .keepAlways
        add(summary)
        net.tap()
        check("-$70.00")
        check("Savings unavailable")
        web.buttons["Close"].tap()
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
        func root(line: UInt = #line) {
            let back = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'Back'")).firstMatch
            XCTAssertTrue(back.waitForNonExistence(timeout: 3), "Root still has Back", line: line)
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
        root()
        capture("Account after date changes")
        tab("Wealth")
        let source = web.buttons.matching(NSPredicate(format: "label CONTAINS 'Sample bank' AND label CONTAINS '0.99' AND label CONTAINS '2026-09-29'")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        root()
        capture("Known total")
        tab("Data Input")
        XCTAssertTrue(app.buttons["Income statement"].waitForExistence(timeout: 8))
        root()
        tab("Income statement")
        let back = web.buttons.matching(NSPredicate(format: "label ENDSWITH 'Back'")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        back.tap()
        XCTAssertTrue(app.buttons["Income statement"].waitForExistence(timeout: 8))
        tab("Review")
        XCTAssertTrue(app.buttons["Manual Review"].waitForExistence(timeout: 10))
        root()
        tab("Settings")
        XCTAssertTrue(app.buttons["Exit sample"].waitForExistence(timeout: 8))
        root()
        capture("Settings")
        tab("Overview")
        bank("Closing balance")
        root()
    }
}

extension CoverageUITests {
    /// Keep broker lots but merge venue aliases. Change display settings before visiting Wealth.
    @MainActor func testListingCoverage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-CoverageFixture"]
        let web = app.webViews.firstMatch
        func launch(_ accounts: String) {
            app.launchEnvironment["SamplePortfolio"] = #"{"version":1,"source":"Synthetic","as_of":"2026-09-30","fx":{"source":"Example","as_of":"2026-09-30","aud_per_unit":{"AUD":1,"USD":1.5}},"accounts":[\#(accounts)]}"#
            app.launch()
            app.buttons["Explore sample"].tap()
            waitForPortfolioOverview(web)
        }
        func switchTo(_ code: String) {
            app.buttons["Settings"].tap()
            app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Display currency'")).firstMatch.tap()
            app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",code)).firstMatch.tap()
            app.buttons["Overview"].tap()
            waitForPortfolioOverview(web, currency: code)
        }
        func capture(_ label: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = label
            image.lifetime = .keepAlways
            add(image)
        }
        func holding(_ text: String) -> XCUIElement {
            let result = web.buttons.matching(NSPredicate(format:"label CONTAINS %@",text)).firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 15), text)
            for _ in 0..<9 where !result.isHittable { web.swipeUp() }
            XCTAssertTrue(result.isHittable)
            return result
        }
        let first = #"{"broker":"North","currency":"USD","account_value":50,"cash":0,"holdings":[{"symbol":"VOO","exchange":"ARCA","quote_currency":"USD","market_value":50,"quantity":1}]}"#
        let second = #"{"broker":"West","currency":"USD","account_value":150,"cash":0,"holdings":[{"symbol":"VOO","exchange":"NYSE ARCA","quote_currency":"USD","market_value":100,"quantity":2},{"symbol":"VOO","exchange":"OTHER","quote_currency":"USD","market_value":50,"quantity":1}]}"#
        launch(first + "," + second)
        switchTo("USD")
        let period = web.otherElements.matching(NSPredicate(format: "value == 'All dates'")).firstMatch
        let foundPeriod = period.waitForExistence(timeout: 10)
        recordPortfolioState("USD Overview before date selection")
        XCTAssertTrue(foundPeriod)
        period.tap()
        app.descendants(matching: .any).matching(NSPredicate(format:"label == 'Year to date'")).firstMatch.tap()
        XCTAssertTrue(web.otherElements.matching(NSPredicate(format: "value == 'Year to date'"))
            .firstMatch.waitForExistence(timeout: 10))
        app.buttons["Accounts"].tap()
        app.buttons["Wealth"].tap()
        waitForWealth(web)
        let merged = holding("VOO · NYSE ARCA")
        XCTAssertTrue(merged.label.contains("225.00") && merged.label.contains("3 units"), merged.label)
        XCTAssertEqual(web.buttons.matching(NSPredicate(format:"label CONTAINS 'VOO · NYSE ARCA'")).count,1)
        XCTAssertTrue(holding("VOO · OTHER").label.contains("75.00"))
        capture("Same ticker separate venues")
        merged.tap()
        for broker in ["North","West"] {
            XCTAssertTrue(web.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",broker)).firstMatch.waitForExistence(timeout: 5))
        }
        capture("Broker lots")
        web.buttons["Close"].tap()
        switchTo("AUD")
        app.buttons["Wealth"].tap()
        waitForWealth(web)
        XCTAssertTrue(holding("VOO · NYSE ARCA").label.contains("225.00"))
        app.terminate()
        launch(#"{"broker":"North","currency":"USD","account_value":50,"cash":0,"holdings":[{"symbol":"VOO","exchange":"ARCA","quote_currency":"USD","market_value":50,"quantity":1},{"symbol":"VOO","exchange":"NYSE ARCA","quote_currency":"USD","market_value":50,"quantity":1}]}"#)
        app.buttons["Wealth"].tap()
        waitForWealth(web)
        XCTAssertTrue(holding("VOO · NYSE ARCA").label.contains("Check duplicate"))
        capture("Ambiguous duplicate withheld")
    }
}

extension CoverageUITests {
    @MainActor func testManualQuoteConsent() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ManualFixture"]
        app.launchEnvironment["ManualFixtureID"] = UUID().uuidString
        app.launch()
        app.buttons["Data Input"].tap()
        app.buttons["Add holding"].tap()
        let ticker = app.textFields["Ticker or name"]
        ticker.tap()
        ticker.typeText("QLTY")
        let venue = app.textFields["Exchange"]
        venue.tap()
        venue.typeText("ASX")
        let consent = app.switches.matching(NSPredicate(format:"label CONTAINS 'Betashares fund'")).firstMatch
        XCTAssertTrue(consent.waitForExistence(timeout: 5))
        if !consent.isHittable { app.swipeUp() }
        XCTAssertEqual(consent.value as? String, "0")
        consent.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(consent.value as? String, "1")
        if !ticker.isHittable { app.swipeDown() }
        ticker.tap()
        ticker.typeText("A")
        XCTAssertEqual(consent.value as? String, "0")
        ticker.typeText(XCUIKeyboardKey.delete.rawValue)
        let exact = app.buttons["Use exact ticker"]
        if !exact.isHittable { app.swipeUp() }
        exact.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Public quote unavailable'")).firstMatch.waitForExistence(timeout: 5))
    }
}
