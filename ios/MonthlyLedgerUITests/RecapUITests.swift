import XCTest

final class RecapUITests: XCTestCase {
    @MainActor
    func testMilestone() {
        let app = XCUIApplication()
        app.launchArguments = ["-GroupedReviewFixture", "-MilestoneFixture", "-reviewSoundEffects", "YES"]
        app.launch()
        app.buttons["Explore sample"].tap()
        XCTAssertTrue(app.buttons["Review"].waitForExistence(timeout: 20))
        app.buttons["Review"].tap()
        app.buttons["Manual Review"].tap()
        app.buttons["card.category.Groceries"].tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 5))
        app.buttons["Finish Review"].tap()
        XCTAssertTrue(app.staticTexts["100 transactions reviewed"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testExplicitFinishAndUndo() {
        let app = XCUIApplication()
        app.launchArguments = ["-GroupedReviewFixture", "-ledger.displayCurrency", "AUD"]
        app.launch()
        app.buttons["Explore sample"].tap()
        let review = app.buttons["Review"]
        XCTAssertTrue(review.waitForExistence(timeout: 20))
        review.tap()
        app.buttons["Manual Review"].tap()
        let sound = app.buttons["review.effects"]
        let wasOff = sound.value as? String == "Off"
        if wasOff { sound.tap() }
        XCTAssertEqual(sound.value as? String, "On")
        let finish = app.buttons["Finish Review"]
        func expect(_ value: String) {
            let label = app.staticTexts.matching(NSPredicate(format:
                "label CONTAINS 'Expenses reviewed this session' AND label CONTAINS %@", value)).firstMatch
            XCTAssertTrue(label.waitForExistence(timeout: 5))
        }
        func resume() {
            let button = app.buttons["Start next session"]
            if !button.isHittable { app.swipeUp() }
            button.tap()
        }
        finish.tap()
        expect("0.00")
        resume()
        app.buttons["card.category.Groceries"].tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 5))
        finish.tap()
        expect("359.91")
        let undo = app.buttons["review.undo"]
        if !undo.isHittable { app.swipeUp() }
        undo.tap()
        finish.tap()
        expect("0.00")
        resume()
        sound.tap()
        XCTAssertEqual(sound.value as? String, "Off")
        app.buttons["card.category.Groceries"].tap()
        XCTAssertTrue(app.staticTexts["Yarra Studio"].waitForExistence(timeout: 5))
        finish.tap()
        expect("359.91")
        sound.tap()
        XCTAssertEqual(sound.value as? String, "On")
        resume()
        app.buttons["card.category.Health"].tap()
        XCTAssertTrue(app.staticTexts["Zephyr Books"].waitForExistence(timeout: 5))
        app.buttons["card.category.Shopping"].tap()
        expect("133.22")
        XCTAssertTrue(app.staticTexts["cumulative.total"].label.contains("493.13"))
        finish.tap()
        XCTAssertTrue(finish.waitForNonExistence(timeout: 4))
        app.buttons["Back to Dashboard"].tap()
        review.tap()
        app.buttons["Review session summary"].tap()
        expect("133.22")
        XCTAssertTrue(app.staticTexts["cumulative.total"].label.contains("493.13"))
        XCTAssertFalse(finish.exists)
        if wasOff { sound.tap() }
    }
}

extension RecapUITests {
    @MainActor
    func testRelocatedPickersAndEmptyState() {
        let app = XCUIApplication()
        for (section, control) in [("Data Input", "Import PDFs"), ("Data Input", "Import folder"),
                                   ("Data Input", "Import Desktop Dashboard"), ("Settings", "Import merchant rules")] {
            app.launch()
            XCTAssertTrue(app.buttons["Explore sample"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["Review"].isEnabled)
            if !section.isEmpty { app.buttons[section].tap() }
            if section == "Settings" {
                XCTAssertTrue(app.buttons["Saved PDF passwords"].exists)
                XCTAssertFalse(app.buttons["USD Exchange Rates"].exists)
            }
            app.buttons[control].tap()
            let cancel = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Cancel'")).firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: 6) || app.buttons["Open"].exists, control)
            app.terminate()
        }
    }
}

extension RecapUITests {
    @MainActor
    func testThreeReveals() {
        let app = XCUIApplication()
        app.launchArguments = ["-GroupedReviewFixture", "-reviewSoundEffects", "YES"]
        app.launch()
        app.buttons["Explore sample"].tap()
        XCTAssertTrue(app.buttons["Review"].waitForExistence(timeout: 20))
        app.buttons["Review"].tap()
        app.buttons["Manual Review"].tap()
        for category in ["Groceries", "Health", "Shopping"] {
            app.buttons["card.category." + category].tap()
        }
        XCTAssertTrue(app.staticTexts["All cards reviewed"].waitForExistence(timeout: 5))
        app.buttons["Finish Review"].tap()
        XCTAssertTrue(app.buttons["Finish Review"].waitForNonExistence(timeout: 4))
        app.buttons["Back to Dashboard"].tap()
    }
}
