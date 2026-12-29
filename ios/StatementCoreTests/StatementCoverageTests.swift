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
