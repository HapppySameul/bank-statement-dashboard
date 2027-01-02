import XCTest
import UIKit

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
        let entry = app.buttons["Review"]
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
        let entry = app.buttons["Review"]
        let home = app.buttons["Back to Dashboard"]
        func check(_ name: String, _ count: Int) {
            let row = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label ENDSWITH %@", name, String(count)))
            XCTAssertTrue(row.firstMatch.waitForExistence(timeout: 4))
        }
        app.buttons["card.category.Groceries"].tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 6))
        app.buttons["Finish Review"].tap()
        check("Merchants reviewed", 1)
        check("Transactions reviewed", 18)
        check("Uncertain transactions left", 4)
        home.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 12))
        entry.tap()
        app.buttons["Manual Review"].tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 6))
        app.buttons["card.category.Health"].tap()
        XCTAssertTrue(app.staticTexts["Zephyr Books"].waitForExistence(timeout: 6))
        app.buttons["card.category.Shopping"].tap()
        check("Merchants reviewed", 2)
        check("Transactions reviewed", 4)
        check("Uncertain transactions left", 0)
        home.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 12))
        entry.tap()
        app.buttons["Review session summary"].tap()
        check("Transactions reviewed", 4)
    }

    @MainActor
    private func launchFirstRunSample() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ManualFixture", "-WelcomeFixture", "-ledger.displayCurrency", "AUD"]
        app.launchEnvironment["ManualFixtureID"] = UUID().uuidString
        app.launch()
        let sample = app.buttons["Try sample data"]
        XCTAssertTrue(sample.waitForExistence(timeout: 10))
        sample.tap()
        return app
    }

    @MainActor
    func testDashboardSwipeReturn() {
        let app = launchFirstRunSample()
        let web = app.webViews.firstMatch
        let title = web.staticTexts["Bank Statement Dashboard"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        // Start on headings, outside the search field, charts and horizontally scrollable tables.
        let wealth = web.staticTexts["Estimated net worth · partial"]
        let accounts = web.staticTexts["Accounts & reconciliation"]
        func swipe(from heading: XCUIElement, to next: XCUIElement, tab: String, forward: Bool) {
            let start = heading.coordinate(withNormalizedOffset: CGVector(dx: forward ? 0.9 : 0.1, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: forward ? -120 : 120, dy: 0)))
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons[tab].isSelected)
        }
        swipe(from: title, to: wealth, tab: "Wealth", forward: true)
        swipe(from: wealth, to: accounts, tab: "Accounts", forward: true)
        swipe(from: accounts, to: wealth, tab: "Wealth", forward: false)
        swipe(from: wealth, to: title, tab: "Overview", forward: false)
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
        let app = launchFirstRunSample()
        let queue = app.buttons["Review"]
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
        app.buttons["Settings"].tap()
        app.buttons["Exit sample"].tap()
    }

    @MainActor
    func testSampleShowsReconciledMonthlyReview() {
        let app = launchFirstRunSample()

        XCTAssertTrue(app.staticTexts["Bank Statement Dashboard"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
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
        app.buttons["Exit sample"].tap()
        XCTAssertTrue(app.buttons["Explore sample"].waitForExistence(timeout: 5))
        app.buttons["Data Input"].tap()
        XCTAssertTrue(app.buttons["Import folder"].exists)
        XCTAssertFalse(app.buttons["Import Desktop Dashboard"].exists)
        XCTAssertTrue(app.buttons["Import brokerage statement"].exists)
        XCTAssertTrue(app.buttons["Manage bank statements & backups"].exists)
        XCTAssertTrue(app.buttons["Import results"].exists)
        app.buttons["Import results"].tap()
        XCTAssertTrue(app.navigationBars["Import results"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.buttons["statements.pdf"].tap()
        // Files exposes Cancel as an accessibility container on newer runtimes.
        let cancel = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Cancel")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10) || app.buttons["Open"].exists)
    }

    @MainActor
    func testOverviewMonthPreviewAndNavigation() {
        let app = launchFirstRunSample()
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

        XCTAssertTrue(web.staticTexts["Category breakdown"].waitForExistence(timeout: 5))
        app.buttons["Data Input"].tap()
        app.buttons["Income statement"].tap()
        XCTAssertTrue(web.staticTexts["Income statement"].waitForExistence(timeout: 5))
        app.buttons["Overview"].tap()
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
    }

    @MainActor
    func testSampleOpensInteractiveWebDashboard() throws {
        let app = launchFirstRunSample()

        guard app.staticTexts["Bank Statement Dashboard"].waitForExistence(timeout: 20) else {
            return XCTFail("The dashboard title did not appear.")
        }
        for name in ["Overview", "Wealth", "Accounts", "Data Input", "Review", "Settings"] {
            XCTAssertTrue(app.buttons[name].isHittable)
        }
        XCTAssertFalse(app.buttons["More"].exists)
        XCTAssertFalse(app.buttons["Review categories"].exists)
        app.buttons["Accounts"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Accounts & reconciliation"].waitForExistence(timeout: 10))
        app.buttons["Wealth"].tap()
        // Wealth groups positions by listing. Individual names are on the detail sheet.
        let fund = app.webViews.buttons.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "DEMO", "25 units"
        )).firstMatch
        guard fund.waitForExistence(timeout: 10) else {
            return XCTFail("The holding symbol and quantity were missing from the investment controls.")
        }
        XCTAssertTrue(fund.label.contains("2,575.00"))
        XCTAssertTrue(app.staticTexts["$4,140.00"].exists)
        fund.tap()
        let close = app.webViews.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.webViews.staticTexts["Sample index fund"].exists)
        XCTAssertTrue(app.webViews.staticTexts["Example broker · 2026-03-31"].exists)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "Dashboard investment overview"
        preview.lifetime = .keepAlways
        add(preview)

        app.buttons["Data Input"].tap()
        let history = app.buttons["Transactions"]
        XCTAssertTrue(history.exists)
        history.tap()
        XCTAssertTrue(app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "3 matching transactions")).firstMatch.waitForExistence(timeout: 10))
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
    func testInlineRecommendation() {
        let app = launchDeck()
        XCTAssertTrue(app.buttons["card.category.Groceries"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Merchant research and AI help"].exists)
        XCTAssertTrue(app.staticTexts["card.suggestion"].exists)
        app.buttons["review.skip"].tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["card.suggestion"].exists)
    }

    @MainActor
    func testLargePartial() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-GroupedReviewFixture", "-LargeAdviceFixture"]
        app.launch()
        app.buttons["Explore sample"].tap()
        let review = app.buttons["Review"]
        XCTAssertTrue(review.waitForExistence(timeout: 20))
        review.tap()
        let start = app.buttons["Start AI Review"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        app.buttons["Preview only"].tap()
        func inspect() throws -> (String, Set<String>) {
            let button = app.buttons["Inspect exact prompt"]
            XCTAssertTrue(button.waitForExistence(timeout: 8))
            button.tap()
            let json = try XCTUnwrap(app.staticTexts["batch.prompt"].label.split(separator: "\n").last)
            let request = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            let businesses = try XCTUnwrap(request["businesses"] as? [[String: String]])
            button.tap()
            return (try XCTUnwrap(request["batch"] as? String), Set(businesses.compactMap { $0["id"] }))
        }
        let (batch, ids) = try inspect()
        XCTAssertGreaterThan(ids.count, 30)
        let id = try XCTUnwrap(ids.first)
        let response = """
        {"version":1,"batch":"\(batch)","results":[{"id":"\(id)","category":"Shopping","confidence":"low","mixed":true,"explanation":"Mixed","sources":[]}]}
        """
        UIPasteboard.general.setItems([["public.utf8-plain-text": response]], options: [.localOnly: true])
        let paste = app.buttons["Paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 8))
        paste.tap()
        let validate = app.buttons["Validate and preview"]
        if !validate.isHittable { app.swipeUp() }
        validate.tap()
        let next = app.buttons["Copy or import \(ids.count - 1) remaining"]
        guard next.waitForExistence(timeout: 10) else {
            capture("Missing continuation", in: app)
            return XCTFail("Missing continuation. " + app.staticTexts["batch.coverage"].debugDescription.prefix(180))
        }
        next.tap()
        let (same, rest) = try inspect()
        XCTAssertEqual(same, batch)
        XCTAssertEqual(rest, ids.subtracting([id]))
    }

    @MainActor
    func testSixteen() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-GroupedReviewFixture", "-AdviceFixture"]
        app.launch()
        app.buttons["Explore sample"].tap()
        let review = app.buttons["Review"]
        XCTAssertTrue(review.waitForExistence(timeout: 20))
        review.tap()
        let start = app.buttons["Start AI Review"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        app.buttons["Preview only"].tap()
        let inspect = app.buttons["Inspect exact prompt"]
        XCTAssertTrue(inspect.waitForExistence(timeout: 10))
        inspect.tap()
        let json = try XCTUnwrap(app.staticTexts["batch.prompt"].label.split(separator: "\n").last)
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let businesses = try XCTUnwrap(request["businesses"] as? [[String: String]])
        XCTAssertEqual(businesses.count, 16)
        guard businesses.count == 16 else { return }
        let batch = try XCTUnwrap(request["batch"] as? String)
        let results: [[String: Any]] = businesses.map { business in
            let high = ["skybus","kfc","decathlon","bunnings","klook","opal","miniso","jetstar","amcal"].contains(business["name"]!.lowercased())
            return ["id":business["id"]!, "category":"Shopping", "confidence":high ? "high":"low",
                    "mixed":!high, "explanation":"Test", "sources":["https://example.org"]]
        }
        app.navigationBars["AI-assisted Review"].buttons["Done"].tap()
        start.tap()
        app.buttons["Preview only"].tap()
        let data = try JSONSerialization.data(withJSONObject: ["version":1, "batch":batch, "results":results])
        UIPasteboard.general.setItems([["public.utf8-plain-text": String(decoding: data, as: UTF8.self)]],
                                      options: [.localOnly: true])
        let paste = app.buttons["Paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 8))
        paste.tap()
        let validate = app.buttons["Validate and preview"]
        if !validate.isHittable { app.swipeUp() }
        validate.tap()
        let coverage = app.staticTexts["batch.coverage"]
        XCTAssertTrue(coverage.waitForExistence(timeout: 8))
        XCTAssertEqual(coverage.label, "16 of 16 groups answered · 5 bulk eligible · 11 held")
        app.buttons["Select eligible singles"].tap()
        app.buttons["Confirm 5 groups"].tap()
        let undo = app.buttons["Undo batch"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["5 payments applied · 11 groups still pending"].exists)
        undo.tap()
        XCTAssertTrue(coverage.waitForExistence(timeout: 5))
    }

    @MainActor
    func testCodexBatch() throws { try importCodex(smart: false) }

    @MainActor
    func testCodexSmartQuotes() throws { try importCodex(smart: true) }

    @MainActor
    private func importCodex(smart: Bool) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-GroupedReviewFixture"]
        app.launch()
        app.buttons["Explore sample"].tap()
        let review = app.buttons["Review"]
        XCTAssertTrue(review.waitForExistence(timeout: 20))
        review.tap()
        let ai = app.buttons["Start AI Review"]
        XCTAssertTrue(ai.waitForExistence(timeout: 10))
        ai.tap()
        app.buttons["Preview only"].tap()
        let copy = app.buttons["batch.copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 8))
        XCTAssertTrue(copy.isEnabled)
        XCTAssertEqual(app.staticTexts["batch.count"].label, "1 ready · 2 kept local")
        copy.tap()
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
        let response = """
        {"version":1,"batch":"\(batch)","results":[{"id":"\(id)","category":"Groceries","confidence":"high","mixed":false,"explanation":"Shop","sources":["https://example.org"]}]}
        """
        var opening = false
        let formatted = smart ? response.replacingOccurrences(of: "https://example.org",
            with: #"[https://example.org](https://example.org)","<https://example.org/menu-items>"#) : response
        let pasted = String(formatted.map { character -> Character in
            guard smart && character == "\"" else { return character }
            opening.toggle()
            return opening ? "“" : "”"
        })
        let entire = smart ? "Here are the results.\n```json\n" + pasted + "\n```\nPlease review." : pasted
        editor.typeText(entire)
        XCTAssertEqual(editor.value as? String, entire)
        let validate = app.buttons["Validate and preview"]
        if !validate.isHittable { app.swipeUp() }
        validate.tap()
        XCTAssertFalse(app.alerts["Review stopped"].exists)
        let accept = app.buttons["Accept Groceries for all 18"]
        if !accept.isHittable { app.swipeUp() }
        accept.tap()
        if !app.buttons["Confirm 1 groups"].isHittable { app.swipeDown() }
        app.buttons["Confirm 1 groups"].tap()
        let undo = app.buttons["Undo batch"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        undo.tap()
        app.navigationBars["AI-assisted Review"].buttons["Done"].tap()
        ai.tap()
        app.buttons["Preview only"].tap()
        XCTAssertTrue(app.buttons["Select eligible singles"].waitForExistence(timeout: 8))
        XCTAssertFalse(copy.exists)
        app.navigationBars["AI-assisted Review"].buttons["Done"].tap()
        app.buttons["Manual Review"].tap()
        XCTAssertTrue(app.buttons["card.category.Groceries"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Merchant research and AI help"].exists)
        XCTAssertTrue(app.staticTexts["card.suggestion"].exists)
        app.buttons["review.skip"].tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["card.suggestion"].exists)
    }
}

extension MonthlyReviewUITests {
    @MainActor
    func testAutomaticOperation() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AllAdviceFixture"]
        app.launch()
        app.buttons["Explore sample"].tap()
        XCTAssertTrue(app.buttons["Review"].waitForExistence(timeout: 60))
        app.buttons["Review"].tap()
        XCTAssertTrue(app.buttons["Start AI Review"].waitForExistence(timeout: 30))
        app.buttons["Start AI Review"].tap()
        let start = app.buttons["all.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        let copy = app.buttons["all.copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["all.count"].label.contains("3 applied"))
        XCTAssertTrue(app.staticTexts["all.coverage"].label.replacingOccurrences(of: ",", with: "").contains("1145 kept local"))
        copy.tap()
        let inspect = app.buttons["Inspect request"]
        inspect.tap()
        let prompt = app.staticTexts["all.prompt"].label
        inspect.tap()
        let json = try XCTUnwrap(prompt.split(separator: "\n").last)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let businesses = try XCTUnwrap(object["businesses"] as? [[String]])
        XCTAssertEqual(businesses.count, 14)
        XCTAssertFalse(prompt.contains("Private Example"))
        let clear = try XCTUnwrap(businesses.first { $0[1] == "Netflix" }?.first)
        XCTAssertFalse(businesses.contains { $0[1] == "KFC" })
        let id = try XCTUnwrap(businesses.first { $0[1] == "Bunnings" }?.first)
        let batch = try XCTUnwrap(object["batch"] as? String)
        let result = """
        Here is the reply
        {"version":2,"batch":"\(batch)","results":[["\(clear)","Entertainment",90,false,"Streaming","https://netflix.com"],["\(id)","Shopping",98,true,"Mixed","https://bunnings.com.au"]]}
        """
        UIPasteboard.general.setItems([["public.utf8-plain-text":result]], options:[.localOnly:true])
        app.buttons["Paste"].firstMatch.tap()
        let apply = app.buttons["all.apply"]
        if !apply.isHittable { app.swipeUp() }
        apply.tap()
        let coverage = app.staticTexts["all.coverage"]
        XCTAssertTrue(coverage.waitForExistence(timeout: 10))
        XCTAssertTrue(coverage.label.contains("1 need review"), coverage.label)
        XCTAssertTrue(coverage.label.contains("12 unanswered"))
        XCTAssertTrue(app.staticTexts["all.count"].label.contains("4 applied"))
        app.buttons["Undo entire review"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["all.count"].label.contains("3 clear matches"))
    }
}

extension MonthlyReviewUITests {
    @MainActor func testWorldwideOperation() throws { try worldwide(stemFixture: false) }
    @MainActor func testKnownStemContradiction() throws { try worldwide(stemFixture: true) }

    @MainActor private func worldwide(stemFixture: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-WorldwideFixture", "-ResetWorld"]
        if stemFixture { app.launchArguments.append("-StemFixture") }
        func openReview() {
            app.launch()
            app.buttons["Explore sample"].tap()
            XCTAssertTrue(app.buttons["Review"].waitForExistence(timeout: 60))
            app.buttons["Review"].tap()
            XCTAssertTrue(app.buttons["Start AI Review"].waitForExistence(timeout: 30))
            app.buttons["Start AI Review"].tap()
        }
        openReview()
        XCTAssertTrue(app.buttons["all.labels"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["all.start"].isEnabled)
        app.buttons["all.labels"].tap()
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 8))
        app.switches.firstMatch.tap()
        app.switches.firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        app.buttons["all.start"].tap()
        XCTAssertTrue(app.buttons["all.copy"].waitForExistence(timeout: 12))
        app.buttons["all.copy"].tap()
        let inspect = app.buttons["Inspect request"]
        inspect.tap()
        let prompt = app.staticTexts["all.prompt"].label
        inspect.tap()
        XCTAssertFalse(prompt.contains("Jane"))
        XCTAssertFalse(prompt.contains("Private"))
        let json = try XCTUnwrap(prompt.split(separator: "\n").last)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let businesses = try XCTUnwrap(object["businesses"] as? [[String]])
        if stemFixture {
            XCTAssertEqual(Set(businesses.map { $0[1] }), ["Eurostar Ltd", "Trenitalia Ltd"])
        } else { XCTAssertEqual(businesses.count, 1002) }
        let batch = try XCTUnwrap(object["batch"] as? String)
        let categories = ["Cinema":"Entertainment","Bakery":"Cafes & Drinks","Restaurant":"Dining & Takeaway",
                          "Hotel":"Travel","Cafe":"Cafes & Drinks","Pharmacy":"Health"]
        let results = businesses.map { entry -> [Any] in
            let parts = entry[1].components(separatedBy: " ")
            if stemFixture {
                return [entry[0], parts.first == "Eurostar" ? "Health" : "Transport", 99, false,
                        "Rail operator", "https://" + parts.first!.lowercased() + ".com"]
            }
            let label = categories[parts.last!]!
            return [entry[0],label,parts.first == "Auroraaab" ? 89 : 90,parts.first == "Auroraaac",
                    entry[1],"https://" + parts.first!.lowercased() + ".com"]
        }
        let data = try JSONSerialization.data(withJSONObject: ["version":2,"batch":batch,"results":results])
        let full = "Here is the analysis.\n```json\n" + String(decoding: data, as: UTF8.self) + "\n```\nDone."
        UIPasteboard.general.setItems([["public.utf8-plain-text":full]], options:[.localOnly:true])
        app.buttons["Paste"].firstMatch.tap()
        let apply = app.buttons["all.apply"]
        if !apply.isHittable { app.swipeUp() }
        apply.tap()
        let undo = app.buttons["Undo entire review"]
        XCTAssertTrue(undo.waitForExistence(timeout: 20))
        if stemFixture {
            XCTAssertTrue(app.buttons["all.copy"].waitForNonExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["all.count"].label.contains("1 applied"))
            XCTAssertTrue(app.staticTexts["all.coverage"].label.contains("1 need review"))
            app.buttons["all.exceptions"].tap()
            XCTAssertTrue(app.staticTexts["Eurostar Ltd"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.staticTexts["card.suggestion"].exists)
            return
        }
        func check() {
            let count = app.staticTexts["all.count"].label.replacingOccurrences(of: ",", with: "")
            XCTAssertTrue(count.contains("1000 applied") && count.contains("1001 payments"),count)
            XCTAssertTrue(app.staticTexts["all.coverage"].label.contains("2 need review"))
            XCTAssertFalse(app.buttons["all.copy"].exists)
        }
        check()
        XCTAssertTrue(app.staticTexts["all.coverage"].label.contains("4 kept local"))
        let exceptions = app.buttons["all.exceptions"]
        if !exceptions.isHittable { app.swipeUp() }
        exceptions.tap()
        XCTAssertTrue(app.staticTexts["0 of 4 groups"].waitForExistence(timeout: 8),
                      app.staticTexts.allElementsBoundByIndex.map(\.label).filter { $0.contains("groups") }.description)
        XCTAssertFalse(app.staticTexts["card.suggestion"].exists)
        app.terminate()
        app.launchArguments = ["-WorldwideFixture"]
        openReview()
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        check()
        undo.tap()
        XCTAssertTrue(app.buttons["all.start"].waitForExistence(timeout: 12))
    }

    @MainActor func testFreshSessions() {
        continueAfterFailure = false
        let app = launchDeck()
        app.buttons["card.category.Groceries"].tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 6))
        app.buttons["Finish Review"].tap()
        let start = app.buttons["Start next session"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        start.tap()
        app.buttons["Finish Review"].tap()
        XCTAssertTrue(app.staticTexts["session.total"].label.contains("0.00"))
        XCTAssertTrue(app.staticTexts["cumulative.total"].label.contains("359.91"))
        XCTAssertFalse(app.buttons["review.undo"].isEnabled)
        start.tap()
        app.buttons["card.category.Health"].tap()
        XCTAssertTrue(app.staticTexts["Zephyr Books"].waitForExistence(timeout: 6))
        app.buttons["Finish Review"].tap()
        XCTAssertTrue(app.staticTexts["session.total"].label.contains("98.10"))
        XCTAssertTrue(app.staticTexts["cumulative.total"].label.contains("458.01"))
    }
}
