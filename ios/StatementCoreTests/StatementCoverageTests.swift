import XCTest
@testable import StatementCore

final class StatementCoverageTests: XCTestCase {
    func testStoredBalancesAndAccountIdentity() throws {
        var ledger = Ledger()
        for id in ["a", "b"] {
            let statement = Statement(accountID: id, accountLabel: "Same display label",
                                      start: "2026-07-29", end: "2026-08-28",
                                      openingCents: 500, closingCents: id == "a" ? 490 : 489,
                                      transactions: [Transaction(date: "2026-08-01", description: "Test",
                                                                  cents: -10, balanceCents: 490)])
            _ = try ledger.add(statement)
            if id == "a" {
                XCTAssertEqual(try ledger.add(statement), .duplicate)
            } else {
                XCTAssertThrowsError(try ledger.add(statement))
            }
        }
        let candidates = try XCTUnwrap(StatementValuations.report(ledger)["bankCandidates"] as? [[String: Any]])
        XCTAssertEqual(Set(candidates.compactMap { $0["coverage_id"] as? Int }).count, 2)
        XCTAssertEqual(candidates.compactMap { $0["reconciled"] as? Bool }, [true, false])
        let data = try DashboardPayload.local(ledger).statements
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(Set(rows.compactMap { $0["coverage_id"] as? Int }).count, 2)
        XCTAssertEqual(rows.compactMap { $0["reconciled"] as? Bool }, [true, false])
        XCTAssertEqual(rows.last?["balance_difference"] as? Double, 0.01)
    }

    func testBrokersSharingMaskedLabelKeepSeparateCoverage() throws {
        var ledger = Ledger()
        for id in ["a", "b"] {
            let item = BrokerageStatement(accountID: id, accountLabel: "Broker", start: "2026-01-01",
                                          end: "2026-03-31", currency: "AUD", openingCents: 100,
                                          closingCents: 100, cashCents: 100, holdings: [],
                                          checks: id == "a" ? ["Closing holdings plus cash"] : [])
            _ = try ledger.add(.brokerage(item))
        }
        let rows = try XCTUnwrap(StatementValuations.report(ledger)["investmentStatements"] as? [[String: Any]])
        XCTAssertEqual(Set(rows.compactMap { $0["coverage_id"] as? Int }).count, 2)
        XCTAssertEqual(rows.filter { $0["reconciled"] as? Bool == true }.count, 1)
    }
}

extension StatementCoverageTests {
    func testMixedDatesDoNotProduceCombinedTotal() throws {
        var ledger = Ledger()
        for (id, month) in [("A", "07"), ("B", "08")] {
            _ = try ledger.add(Statement(accountID: id, accountLabel: id, start: "2026-\(month)-01",
                                         end: "2026-\(month)-31", openingCents: 100, closingCents: 100, transactions: []))
        }
        let months = try XCTUnwrap(StatementValuations.report(ledger)["months"] as? [[String: Any]])
        XCTAssertEqual(months.compactMap { $0["complete"] as? Bool }, [false, false])
        XCTAssertEqual(months.compactMap { $0["cash"] as? Double }, [1, 1])
    }
}

extension StatementCoverageTests {
    func testScanRequiresEverySectionToReconcile() {
        func section(_ closing: Int64) -> Statement {
            Statement(accountID: "a", accountLabel: "Example", start: "2026-08-01", end: "2026-08-31",
                      openingCents: 100, closingCents: closing, transactions: [
                        Transaction(date: "2026-08-10", description: "Credit", cents: 90, balanceCents: 190),
                        Transaction(date: "2026-08-12", description: "Debit", cents: -50, balanceCents: 140)])
        }
        XCTAssertTrue(ImportedStatement.bank([section(140)]).readyForScanApproval)
        XCTAssertFalse(ImportedStatement.bank([section(140), section(141)]).readyForScanApproval)
        XCTAssertFalse(ImportedStatement.bank([]).readyForScanApproval)
    }
}

extension StatementCoverageTests {
    func testScopedRemovalAndRecovery() throws {
        var ledger = Ledger()
        for id in ["A","B"] {
            let s = Statement(accountID: id, accountLabel: id, start: "2026-07-01", end: "2026-07-31",
                              openingCents: 100, closingCents: 100, transactions: [])
            _ = try ledger.importVerified(.bank([s]), fingerprint: id)
        }
        let original = ledger
        try ledger.removeBankPeriod(original.statements[0])
        XCTAssertFalse(ledger.hasImported("A"))
        XCTAssertTrue(ledger.hasImported("B"))
        XCTAssertEqual(ledger.statements, [original.statements[1]])
        XCTAssertEqual(try ledger.recoverBanks(from: original), 1)
        XCTAssertThrowsError(try ledger.recoverBanks(from: original))
        XCTAssertEqual(ledger.statements.count, 2)
    }
}

extension StatementCoverageTests {
    func testUndoRestoresOnlyMatchingInterimCloses() throws {
        var ledger = Ledger()
        for end in ["15","31"] {
            _ = try ledger.add(Statement(accountID: "A", accountLabel: "Bank", start: "2026-07-01",
                                         end: "2026-07-" + end, openingCents: 50, closingCents: 50, transactions: []))
        }
        let backup = ledger
        XCTAssertEqual(backup.cashSnapshots.count, 2)
        try ledger.removeBankPeriod(backup.statements[0])
        XCTAssertTrue(ledger.cashSnapshots.isEmpty)
        XCTAssertEqual(try ledger.recoverBanks(from: backup), 1)
        XCTAssertEqual(ledger.cashSnapshots, backup.cashSnapshots)
    }
}
