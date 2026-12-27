import XCTest

final class MonthlyReviewUITests: XCTestCase {
    @MainActor
    private func launchDeck(large: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-GroupedReviewFixture"]
        if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM",
                                    "-UIAccessibilityReduceMotionEnabled", "YES"]
        }
        app.launch()
        app.buttons["Explore sample"].tap()
        let entry = app.buttons["Review categories"]
        XCTAssertTrue(entry.waitForExistence(timeout: 20))
        entry.tap()
        XCTAssertTrue(app.buttons["Manual Review"].waitForExistence(timeout: 10))
        app.buttons["Manual Review"].tap()
        return app
    }

    @MainActor
    private func capture(_ title: String, in app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = title
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor
    func testPauseDashboardResumeAndFinish() {
        let app = launchDeck()
        let entry = app.buttons["Review categories"]
        let home = app.buttons["Back to Dashboard"]
        func check(_ name: String, _ count: Int) {
            let row = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label ENDSWITH %@", name, String(count)))
            XCTAssertTrue(row.firstMatch.waitForExistence(timeout: 4))
        }
        app.buttons["card.category.Groceries"].tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 6))
        app.buttons["Finish"].tap()
        check("Merchants reviewed", 1)
        check("Transactions reviewed", 18)
        check("Uncertain transactions left", 4)
        home.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 12))
        entry.tap()
        app.buttons["Resume Manual Review"].tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 6))
        app.buttons["card.category.Health"].tap()
        XCTAssertTrue(app.staticTexts["Zephyr Books"].waitForExistence(timeout: 6))
        app.buttons["card.category.Shopping"].tap()
        check("Merchants reviewed", 3)
        check("Transactions reviewed", 22)
        check("Uncertain transactions left", 0)
        home.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 12))
        entry.tap()
        app.buttons["Review session summary"].tap()
        check("Transactions reviewed", 22)
    }

    @MainActor
    func testDashboardSwipeReturn() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Explore sample"].tap()
        let web = app.webViews.firstMatch
        let next = web.buttons["Next section: Spending"]
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        let right = next.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let left = right.withOffset(CGVector(dx: -220, dy: 0))
        right.press(forDuration: 0.05, thenDragTo: left)
        XCTAssertTrue(web.buttons["Next section: Net worth"].waitForExistence(timeout: 4))
        let destination = web.buttons["Next section: Net worth"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        destination.withOffset(CGVector(dx: -220, dy: 0)).press(forDuration: 0.05, thenDragTo: destination)
        XCTAssertTrue(next.waitForExistence(timeout: 4))
    }

    @MainActor
    func testCardRoundSkipSplitUndoAndResume() throws {
        let app = launchDeck()
        let merchant = app.staticTexts["Woolworths"]
        XCTAssertTrue(merchant.waitForExistence(timeout: 8))
        let remember = app.switches["review.remember"]
        XCTAssertTrue(remember.waitForExistence(timeout: 4))
        XCTAssertEqual(remember.value as? String, "1")
        XCTAssertLessThan(remember.frame.minY, app.buttons["card.category.Groceries"].frame.minY)
        remember.tap()
        XCTAssertEqual(remember.value as? String, "0")
        capture("Review cards - 18 transactions", in: app)
        app.buttons["review.preview"].tap()
        let first = app.buttons.matching(NSPredicate(format: "label == %@", "Choose just this payment")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        capture("Preview and split", in: app)
        first.tap()
        XCTAssertTrue(remember.waitForNonExistence(timeout: 5))
        let own = app.buttons["card.category.Health"]
        if !own.isHittable { app.swipeUp() }
        own.tap()
        let undo = app.buttons["review.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        XCTAssertTrue(merchant.exists)
        XCTAssertEqual(remember.value as? String, "1")
        undo.tap()
        let groceries = app.buttons["card.category.Groceries"]
        XCTAssertTrue(groceries.waitForExistence(timeout: 5))
        groceries.tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 8))
        XCTAssertEqual(remember.value as? String, "1")
        remember.tap()
        app.buttons["review.skip"].tap()
        XCTAssertTrue(app.staticTexts["Zephyr Books"].waitForExistence(timeout: 5))
        XCTAssertEqual(remember.value as? String, "1")
        app.buttons["Back to results"].tap()
        let resume = app.buttons["Resume Manual Review"]
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        resume.tap()
        XCTAssertTrue(app.staticTexts["Zephyr Books"].waitForExistence(timeout: 8))
        app.buttons["card.category.Shopping"].tap()
        let revisit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Revisit skipped groups'")).firstMatch
        XCTAssertTrue(revisit.waitForExistence(timeout: 8))
        revisit.tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 5))
        app.buttons["card.category.Health"].tap()
        XCTAssertTrue(app.staticTexts["All cards reviewed"].waitForExistence(timeout: 8))
        capture("Session results", in: app)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Transactions reviewed' AND label CONTAINS '22'")).firstMatch.exists)
        app.buttons["review.undo"].tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testReviewCardsLargeTextAndAudioControl() throws {
        let app = launchDeck(large: true)
        let effects = app.buttons["review.effects"]
        XCTAssertTrue(effects.waitForExistence(timeout: 8))
        let initial = effects.value as? String
        effects.tap()
        XCTAssertEqual(effects.value as? String, initial == "On" ? "Off" : "On")
        XCTAssertFalse(app.buttons["review.sound"].exists)
        effects.tap()
        XCTAssertEqual(effects.value as? String, initial)
        capture("Review cards - accessibility size", in: app)
        let groceries = app.buttons["card.category.Groceries"]
        if !groceries.isHittable { app.swipeUp() }
        XCTAssertTrue(groceries.isHittable)
        groceries.tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testGroupedCategoryReviewAdvancesAndPersistsSample() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Explore sample"].tap()
        let queue = app.buttons["Review categories"]
        XCTAssertTrue(queue.waitForExistence(timeout: 15))
        queue.tap()
        XCTAssertTrue(app.buttons["Manual Review"].waitForExistence(timeout: 10))
        app.buttons["ABN"].tap()
        app.buttons["List review"].tap()
        let remember = app.switches["review.remember"]
        XCTAssertTrue(remember.waitForExistence(timeout: 5))
        XCTAssertEqual(remember.value as? String, "1")
        let help = app.buttons["Merchant research · AI help"]
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        help.tap()
        XCTAssertTrue(app.navigationBars["Merchant research"].waitForExistence(timeout: 5))
        app.buttons["Close"].tap()
        let category = app.buttons["category.Health"]
        if !category.isHittable { app.swipeUp() }
        XCTAssertTrue(category.waitForExistence(timeout: 5))
        category.tap()
        let saved = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Saved Health'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 8))
        app.buttons["Done"].tap()
        queue.tap()
        let reviewed = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Reviewed'")).firstMatch
        XCTAssertTrue(reviewed.waitForExistence(timeout: 5))
        reviewed.tap()
        XCTAssertTrue(app.staticTexts["Health"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.buttons["More"].tap()
        app.buttons["Exit sample"].tap()
    }

    @MainActor
    func testSampleShowsReconciledMonthlyReview() {
        let app = XCUIApplication()
        app.launch()

        let sample = app.buttons["Explore sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 10))
        sample.tap()

        XCTAssertTrue(app.links["Worth"].waitForExistence(timeout: 20))
        app.buttons["More"].tap()
        app.buttons["Monthly review"].tap()
        XCTAssertTrue(app.staticTexts["March 2026"].waitForExistence(timeout: 10))
        for amount in [185, 750] {
            let original = Decimal(amount).formatted(.currency(code: "AUD").presentation(.isoCode))
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", original)).firstMatch.exists)
        }
        XCTAssertTrue(app.staticTexts["Neighbourhood Grocer"].exists)

        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "Monthly review with synthetic data"
        preview.lifetime = .keepAlways
        add(preview)

        app.buttons["Done"].tap()
        app.buttons["More"].tap()
        app.buttons["Exit sample"].tap()
        XCTAssertTrue(sample.waitForExistence(timeout: 5))
        app.buttons["Import"].tap()
        XCTAssertTrue(app.buttons["Import folder"].exists)
        XCTAssertTrue(app.buttons["Import Desktop Dashboard"].exists)
        XCTAssertTrue(app.buttons["Import results"].exists)
        app.buttons["Import PDFs"].firstMatch.tap()
        // Files exposes Cancel as an accessibility container on newer runtimes.
        let cancel = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Cancel")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10) || app.buttons["Open"].exists)
    }

    @MainActor
    func testOverviewMonthPreviewAndNavigation() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Explore sample"].tap()
        let web = app.webViews.firstMatch
        let hint = web.staticTexts["Tap or drag to preview. Double-tap a month for transactions."]
        XCTAssertTrue(hint.waitForExistence(timeout: 20))
        let center = hint.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
            .withOffset(CGVector(dx: 0, dy: 80))
        let details = web.staticTexts["Money in and money out"]
        center.tap()
        XCTAssertFalse(details.exists)
        center.press(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: -90, dy: 0)))
        XCTAssertTrue(hint.isHittable)
        XCTAssertFalse(details.exists)
        center.doubleTap()
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertTrue(web.staticTexts["Mar 2026"].exists)
        let spending = web.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Money out'")).firstMatch
        spending.tap()
        let breakdown = web.staticTexts["Spending by category"]
        XCTAssertTrue(breakdown.waitForExistence(timeout: 5))
        let payment = web.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Train and transport'")).firstMatch
        payment.tap()
        XCTAssertTrue(web.staticTexts["Original AUD"].waitForExistence(timeout: 5))
        let back = web.buttons.matching(NSPredicate(format: "label ENDSWITH 'Back'")).firstMatch
        back.tap()
        XCTAssertTrue(breakdown.waitForExistence(timeout: 5))
        payment.tap()
        XCTAssertTrue(web.staticTexts["Original AUD"].waitForExistence(timeout: 5))
        back.doubleTap()
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        web.buttons["Close"].firstMatch.tap()

        for name in ["Spending", "Net worth", "Accounts & reconciliation", "Income statement", "Transactions"] {
            let next = web.buttons["Next section: \(name)"]
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            next.tap()
        }
        XCTAssertTrue(web.buttons["Next section"].waitForExistence(timeout: 5))
        XCTAssertFalse(web.buttons["Next section"].isEnabled)
    }

    @MainActor
    func testSampleOpensInteractiveWebDashboard() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Explore sample"].tap()

        guard app.staticTexts["Bank Statement Dashboard"].waitForExistence(timeout: 20) else {
            return XCTFail("The dashboard title did not appear.")
        }
        XCTAssertTrue(app.links["Worth"].exists)
        XCTAssertTrue(app.links["Statement"].exists)
        XCTAssertTrue(app.links["Spending"].exists)
        XCTAssertTrue(app.links["Accounts"].exists)

        app.links["Worth"].tap()
        // The dashboard exposes each holding as a drill-down button.
        let fund = app.webViews.buttons.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "DEMO", "Sample index fund"
        )).firstMatch
        guard fund.waitForExistence(timeout: 10) else {
            return XCTFail("The holding symbol and display name were missing from the investment controls.")
        }
        XCTAssertTrue(app.staticTexts["$4,140.00"].exists)
        fund.tap()
        let close = app.webViews.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Example broker"].exists)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "Dashboard investment overview"
        preview.lifetime = .keepAlways
        add(preview)

        let history = app.links["History"]
        XCTAssertTrue(history.exists)
        history.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "3 matching transactions")).firstMatch.waitForExistence(timeout: 10))
        let controls = app.webViews.descendants(matching: .any)
        let review = controls.matching(NSPredicate(format: "label CONTAINS[c] %@", "Show review queue")).firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        review.tap()
        let allRows = controls.matching(NSPredicate(format: "label CONTAINS[c] %@", "Show all transactions")).firstMatch
        XCTAssertTrue(allRows.waitForExistence(timeout: 8))
        allRows.tap()

        let export = app.buttons["Export transactions CSV"]
        XCTAssertTrue(export.exists)
        export.tap()
        XCTAssertTrue(app.otherElements.containing(NSPredicate(format: "label BEGINSWITH %@", "transactions_2026-03")).firstMatch.waitForExistence(timeout: 10))
    }
}

extension MonthlyReviewUITests {
    @MainActor
    func testCodexBatch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-GroupedReviewFixture"]
        app.launch()
        app.buttons["Explore sample"].tap()
        let review = app.buttons["Review categories"]
        XCTAssertTrue(review.waitForExistence(timeout: 20))
        review.tap()
        let ai = app.buttons["AI-assisted Review"]
        XCTAssertTrue(ai.waitForExistence(timeout: 10))
        ai.tap()
        let toggle = app.switches["batch.select.Woolworths"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Prepare batch"].isEnabled)
        app.buttons["Prepare batch"].tap()
        let inspect = app.buttons["Inspect exact prompt"]
        inspect.tap()
        let prompt = app.staticTexts["batch.prompt"].label
        let json = try XCTUnwrap(prompt.split(separator: "\n").last)
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let batch = try XCTUnwrap(request["batch"] as? String)
        let id = try XCTUnwrap((request["businesses"] as? [[String: String]])?.first?["id"])
        inspect.tap()
        let editor = app.textViews.firstMatch
        editor.tap()
        editor.typeText("""
        {"version":1,"batch":"\(batch)","results":[{"id":"\(id)","category":"Groceries","confidence":"high","mixed":false,"explanation":"Shop","sources":["https://example.org"]}]}
        """)
        let validate = app.buttons["Validate and preview"]
        if !validate.isHittable { app.swipeUp() }
        validate.tap()
        app.buttons["Accept Groceries for all 18"].tap()
        app.buttons["Confirm 1 groups"].tap()
        let undo = app.buttons["Undo batch"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        undo.tap()
        app.navigationBars["AI-assisted Review"].buttons["Done"].tap()
        ai.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
    }
}
