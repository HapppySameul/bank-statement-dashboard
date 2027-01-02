import XCTest

final class PortableRecoveryUITests: XCTestCase {
    @MainActor func testPortableRestore() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let phrase = "silentriverocean"
        func start(_ id: String, seed: Bool = false) {
            app.launchArguments = ["-ManualFixture", "-ledger.displayCurrency", "AUD"] + (seed ? ["-PortableSeed"] : [])
            app.launchEnvironment["ManualFixtureID"] = id
            app.launch()
            if seed { checkWealth() }
            app.buttons["Data Input"].tap()
            app.buttons["Manage bank statements & backups"].tap()
        }
        func checkWealth() {
            app.buttons["Wealth"].tap()
            let total = app.webViews.staticTexts["AUD 1,235.00"].firstMatch
            XCTAssertTrue(total.waitForExistence(timeout: 25))
            for ticker in ["VOO", "A200"] {
                let position = app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS %@", ticker)).firstMatch
                XCTAssertTrue(position.waitForExistence(timeout: 10))
            }
        }
        func enter(_ name: String, wrong: Bool = false) {
            let field = app.secureTextFields[name]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText((wrong ? "incorrect" : phrase) + "\n")
        }
        start(UUID().uuidString, seed: true)
        let create = app.buttons["Create portable backup"]
        XCTAssertTrue(create.waitForExistence(timeout: 4))
        create.tap()
        enter("Recovery passphrase")
        enter("Confirm passphrase")
        app.buttons["Save to Files"].tap()
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 12), app.debugDescription)
        save.tap()
        let saved = app.staticTexts["Saved backup filename"]
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        let filename = (saved.label as NSString).deletingPathExtension
        XCTAssertTrue(filename.hasPrefix("MonthlyLedger-"))
        app.terminate()

        let clean = UUID().uuidString
        start(clean)
        func preview(tryWrong: Bool = false) {
            app.buttons["Restore portable backup"].tap()
            let file = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", filename)).firstMatch
            if !file.waitForExistence(timeout: 3) {
                let browse = app.descendants(matching: .any)["Browse"].firstMatch
                if browse.exists { browse.tap() }
                let local = app.descendants(matching: .any)["On My iPhone"].firstMatch
                if local.waitForExistence(timeout: 4), !file.exists { local.tap() }
            }
            XCTAssertTrue(file.waitForExistence(timeout: 10), app.debugDescription)
            file.tap()
            if tryWrong {
                enter("Recovery passphrase", wrong: true)
                app.buttons["Preview backup"].tap()
                let warning = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Wrong passphrase'")).firstMatch
                XCTAssertTrue(warning.waitForExistence(timeout: 8))
                XCTAssertFalse(app.buttons["Confirm restore"].exists)
            }
            enter("Recovery passphrase")
            app.buttons["Preview backup"].tap()
            XCTAssertTrue(app.staticTexts["1 bank account · 3 transactions"].waitForExistence(timeout: 8))
            XCTAssertTrue(app.staticTexts["1 brokerage close · 1 position"].exists)
            XCTAssertTrue(app.staticTexts["1 manual holding"].exists)
            let restriction = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'requires an empty installation'")).firstMatch
            XCTAssertTrue(restriction.exists)
            let exclusions = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Excludes original files'")).firstMatch
            XCTAssertTrue(exclusions.exists)
            for detail in ["PDF passwords", "desktop and legacy portfolio snapshots", "review sessions", "cached display rates"] {
                XCTAssertTrue(exclusions.label.contains(detail))
            }
        }
        preview(tryWrong: true)
        app.staticTexts["1 bank account · 3 transactions"].tap()
        let bank = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'River Bank'")).firstMatch
        XCTAssertTrue(bank.waitForExistence(timeout: 4))
        XCTAssertTrue(bank.label.contains("965.00"))
        bank.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Refund Rose Cafe' AND label CONTAINS '+AUD'")).firstMatch.waitForExistence(timeout: 4))
        app.buttons["Cancel"].tap()
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'River Bank'")).firstMatch.exists)
        preview()
        app.buttons["Confirm restore"].tap()
        XCTAssertTrue(app.buttons["Manage bank statements & backups"].waitForExistence(timeout: 8))
        app.terminate()
        start(clean)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'River Bank'")).firstMatch.exists)
        preview()
        XCTAssertFalse(app.buttons["Confirm restore"].isEnabled)
        app.buttons["Cancel"].tap()
        app.buttons["Done"].tap()
        checkWealth()
    }
}
