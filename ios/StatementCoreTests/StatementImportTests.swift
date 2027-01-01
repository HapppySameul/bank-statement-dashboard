import XCTest
@testable import StatementCore

final class StatementImportTests: XCTestCase {
    func testOrangeEverydayStatementAndDuplicate() throws {
        let statement = try StatementImporter.read(ExampleStatement.orangeEveryday())
        XCTAssertEqual(statement.accountID, PDFStatementLayout.identity("ING", "123456789").id)
        XCTAssertEqual(statement.accountLabel, "ING ••6789")
        XCTAssertEqual(statement.start, "2025-04-01")
        XCTAssertEqual(statement.end, "2025-04-30")
        XCTAssertEqual(statement.transactions.map(\.cents), [15000, -125, -125])
        XCTAssertEqual(statement.transactions.map(\.balanceCents), [16000, 15875, 15750])
        XCTAssertEqual(statement.transactions.map(\.sourcePage), [1, 1, 2])
        XCTAssertEqual(statement.openingCents, 1000)
        XCTAssertEqual(statement.closingCents, 15750)
        var ledger = Ledger()
        XCTAssertEqual(try ledger.add(statement), .added)
        XCTAssertEqual(try ledger.add(statement), .duplicate)
        let payload = try DashboardPayload.local(ledger)
        let reports = try XCTUnwrap(JSONSerialization.jsonObject(with: payload.statements) as? [[String: Any]])
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports.first?["currency"] as? String, "AUD")
        XCTAssertEqual(reports.first?["reconciled"] as? Bool, true)
        XCTAssertThrowsError(try StatementImporter.read(ExampleStatement.orangeEveryday(account: "")))
        XCTAssertThrowsError(try StatementImporter.read(ExampleStatement.orangeEveryday(debit: "-1.20")))
        XCTAssertThrowsError(try StatementImporter.read(ExampleStatement.orangeEveryday(currency: "USD")))
    }

    func testReconciledPDFProducesMonthlyTotals() throws {
        var ledger = Ledger()
        let statement = try StatementImporter.read(ExampleStatement.pdf())
        XCTAssertEqual(try ledger.add(statement), .added)
        XCTAssertEqual(statement.closingCents, 156_500)
        XCTAssertEqual(statement.accountLabel, "BOQ ••1234")
        let march = ledger.review(month: "2026-03")
        XCTAssertEqual(march.debitCents, 18_500)
        XCTAssertEqual(march.creditCents, 75_000)
        XCTAssertEqual(march.transactions.count, 3)
        XCTAssertTrue(march.incompleteAccounts.isEmpty)
    }

    func testReimportSkipsDuplicateAndKeepsDifferentAccounts() throws {
        var ledger = Ledger()
        let first = try StatementImporter.read(ExampleStatement.pdf())
        let second = try StatementImporter.read(ExampleStatement.pdf(account: "99005678"))
        XCTAssertEqual(try ledger.add(first), .added)
        XCTAssertEqual(try ledger.add(StatementImporter.read(ExampleStatement.pdf())), .duplicate)
        XCTAssertEqual(try ledger.add(second), .added)
        XCTAssertEqual(ledger.accountCount, 2)
        XCTAssertEqual(ledger.review(month: "2026-03").debitCents, 37_000)
    }

    func testOneCentRunningBalanceMismatchRejectsStatement() throws {
        XCTAssertThrowsError(try StatementImporter.read(ExampleStatement.pdf(mismatchedBalance: true))) { error in
            guard case ImportError.mismatch(let field, let calculated, let printed) = error else {
                return XCTFail("Expected a reconciliation error, got \(error)")
            }
            XCTAssertTrue(field.contains("page 2"))
            XCTAssertEqual(abs(calculated - printed), 1)
        }
    }

    func testCoverageUsesStatementPeriodsAndAggregateSurvivesReload() throws {
        var ledger = Ledger()
        XCTAssertEqual(try ledger.add(StatementImporter.read(ExampleStatement.pdf())), .added)
        let persisted = try JSONEncoder().encode(ledger)
        let reloaded = try JSONDecoder().decode(Ledger.self, from: persisted)
        XCTAssertEqual(reloaded.months, ["2026-03"])
        XCTAssertEqual(reloaded.review(month: "2026-04").incompleteAccounts, ["BOQ ••1234"])
        XCTAssertEqual(reloaded.review(month: "2026-03").debitCents, 18_500)
    }
}
