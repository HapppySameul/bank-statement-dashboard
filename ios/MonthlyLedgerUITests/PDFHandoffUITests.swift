import XCTest

final class PDFHandoffUITests: XCTestCase {
    // This test uses a dedicated simulator with the two-PDF activity
    // fixture host installed. Never automate the user’s real Files library.
    @MainActor
    func testHandOffTwoPDFsThroughShareSheet() throws {
        guard ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Monthly Ledger PDF import QA" else {
            throw XCTSkip("Launch the fictional two-PDF share fixture host on a dedicated simulator first.")
        }
        let host = XCUIApplication(bundleIdentifier: "com.bankstatementdashboard.QAShareFixture")
        host.activate()
        let share = host.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", "Monthly Ledger")).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 6), "Missing share target")
        guard share.exists else { return }
        share.tap()
        let response = host.staticTexts["2 of 2 PDFs queued"].firstMatch
        XCTAssertTrue(response.waitForExistence(timeout: 10), "Extension didn’t confirm both files")
        guard response.exists else { return }
        host.buttons["Done"].firstMatch.tap()
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["ING.pdf"].waitForExistence(timeout: 12), "Missing ING result")
        XCTAssertTrue(app.staticTexts["UP.pdf"].waitForExistence(timeout: 6), "Missing UP result")

        let unlock = app.buttons["Unlock 2 PDFs"]
        XCTAssertTrue(unlock.waitForExistence(timeout: 6))
        unlock.tap()
        let password = app.secureTextFields["PDF password"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.tap()
        password.typeText("fictional-user-password")
        app.navigationBars["Unlock statement"].buttons["Unlock"].tap()

        let imported = app.staticTexts.matching(identifier: "Imported")
        // One summary label and a successful result for each attachment.
        let complete = NSPredicate(format: "count == 3")
        let expectation = XCTNSPredicateExpectation(predicate: complete, object: imported)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 12), .completed)
    }
}
