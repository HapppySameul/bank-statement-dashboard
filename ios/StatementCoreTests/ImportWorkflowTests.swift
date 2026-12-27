import XCTest
import PDFKit
@testable import StatementCore

final class ImportWorkflowTests: XCTestCase {
    func testVerifiedFingerprintSurvivesRestartAndConflictsLeaveNoReceipt() throws {
        let document = try StatementImporter.readDocument(ExampleStatement.pdf())
        var ledger = Ledger()
        XCTAssertEqual(try ledger.importVerified(document, fingerprint: "one"), 1)
        var reopened = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
        XCTAssertTrue(reopened.hasImported("one"))
        XCTAssertEqual(try reopened.importVerified(document, fingerprint: "one"), 0)
        XCTAssertEqual(try reopened.importVerified(document, fingerprint: "new download"), 0)
        XCTAssertEqual(reopened.statements.count, 1)
        guard case .bank(let entries) = document, let original = entries.first else { return XCTFail() }
        let conflict = Statement(accountID: original.accountID, accountLabel: original.accountLabel,
                                 start: original.start, end: original.end, openingCents: 0, closingCents: 0, transactions: [])
        XCTAssertThrowsError(try reopened.importVerified(.bank([conflict]), fingerprint: "conflict"))
        XCTAssertFalse(reopened.hasImported("conflict"))
        XCTAssertEqual(reopened.statements, entries)
    }

    func testInterimExportAndFullPeriodPreserveHistoryWithoutRepeatingActivity() throws {
        let first = Transaction(date: "2026-02-12", description: "Sample lunch", cents: -200, balanceCents: 800)
        let second = Transaction(date: "2026-03-01", description: "Example credit", cents: 400, balanceCents: 1_200)
        let interim = Statement(accountID: "a", accountLabel: "A", start: "2026-02-01", end: "2026-02-28",
                                openingCents: 1_000, closingCents: 800, transactions: [first])
        let full = Statement(accountID: "a", accountLabel: "A", start: "2026-02-01", end: "2026-03-31",
                             openingCents: 1_000, closingCents: 1_200, transactions: [first, second])
        for order in [[interim, full], [full, interim]] {
            var ledger = Ledger()
            for statement in order { _ = try ledger.add(statement) }
            XCTAssertEqual(ledger.statements.count, 1)
            XCTAssertEqual(ledger.statements.first?.transactions, [first, second])
            let months = try XCTUnwrap(StatementValuations.report(ledger)["months"] as? [[String: Any]])
            XCTAssertEqual(months.compactMap { $0["cash"] as? Double }, [8, 12])
        }
    }

    func testScannedBlankCannotProduceAStatement() throws {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let pdf = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        pdf.beginPDFPage(nil)
        pdf.setFillColor(gray: 1, alpha: 1)
        pdf.fill(bounds)
        pdf.endPDFPage()
        pdf.closePDF()
        XCTAssertThrowsError(try StatementImporter.readDocument(data as Data)) { error in
            guard case ImportError.noText(1) = error else { return XCTFail("Expected an unreadable scan") }
        }
    }

    func testSavedCredentialsAreRequestedOnlyForLockedPDFs() throws {
        let reading = try StatementImporter.inspect(ExampleStatement.pdf(), passwords: [], savedPasswords: {
            XCTFail("An unencrypted PDF should never access saved passwords.")
            return []
        })
        XCTAssertNil(reading.passwordUsed)
        XCTAssertTrue(reading.scannedPages.isEmpty)
    }
}
