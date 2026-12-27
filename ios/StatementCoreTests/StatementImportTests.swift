import XCTest
@testable import StatementCore

final class StatementImportTests: XCTestCase {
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
