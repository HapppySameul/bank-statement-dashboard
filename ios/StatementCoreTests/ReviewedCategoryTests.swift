import XCTest
@testable import StatementCore

final class ReviewedCategoryTests: XCTestCase {
    private func example(_ names: [String]) throws -> DashboardPayload {
        var ledger = Ledger()
        let tx = names.map {
            Transaction(date: "2026-02-03", description: $0, cents: -1201, balanceCents: 0)
        }
        _ = try ledger.add(Statement(accountID: "account-1", accountLabel: "Bank ••0001",
                                     start: "2026-02-01", end: "2026-02-28", openingCents: 0,
                                     closingCents: -1201 * Int64(tx.count), transactions: tx))
        return try DashboardPayload.local(ledger)
    }

    private func source(_ ledger: DashboardPayload, rows: [[String: Any]]) throws -> DashboardPayload {
        try DashboardPayload(transactions: JSONSerialization.data(withJSONObject: rows),
                             statements: ledger.statements, categories: ledger.categories,
                             netWorth: ledger.netWorth, generatedAt: Date())
    }

    func testOnlyUniqueExplicitChoicesCanBeCopied() throws {
        let onPhone = try example(["Central Market", "Double", "Double", "Previously edited", "Personal"])
        let rows = try onPhone.transactionRows()
        var desktop = rows
        for index in desktop.indices {
            desktop[index]["account"] = "Bank • 0001"
            desktop[index]["transaction_id"] = "desktop-\(index)"
            desktop[index]["account_id"] = "desk-1"
            desktop[index]["category_source"] = "dashboard_manual"
            desktop[index]["review_status"] = "reviewed"
            desktop[index]["category"] = "Travel"
        }
        desktop[0]["raw_description"] = "Central   MARKET"
        desktop[4]["category_source"] = "merchant_rule"
        let history = try source(onPhone, rows: desktop)
        let id = try XCTUnwrap(rows[3]["transaction_id"] as? String)
        var choices = DashboardEdits()
        _ = try choices.save("Gifts", for: id, in: onPhone, allFromMerchant: false, forFuture: false)
        let proposal = try choices.reviewedMatches(from: history, edits: DashboardEdits(), in: onPhone)
        XCTAssertEqual(proposal.count, 1)
        choices.accept(proposal)
        XCTAssertEqual(choices.applying(to: rows[0])["category"] as? String, "Travel")
        XCTAssertEqual(choices.applying(to: rows[3])["category"] as? String, "Gifts")
        XCTAssertTrue(try choices.reviewedMatches(from: history, edits: DashboardEdits(), in: onPhone).isEmpty)
        for i in [1,2,4] { XCTAssertEqual(choices.applying(to: rows[i])["review_status"] as? String, "review") }
        let restored = try JSONDecoder().decode(DashboardEdits.self, from: JSONEncoder().encode(choices))
        var later = rows[0]
        later["edit_id"] = "later"
        later["transaction_id"] = "later"
        XCTAssertEqual(restored.applying(to: later)["review_status"] as? String, "review")
    }

    func testAmbiguousIdentityAndWrongDirectionAreSkipped() throws {
        let payload = try example(["One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight"])
        var rows = try payload.transactionRows()
        for i in rows.indices {
            rows[i]["account_id"] = "desk-1"
            rows[i]["category_source"] = "dashboard_manual"
            rows[i]["review_status"] = "reviewed"
            rows[i]["category"] = "Health"
        }
        rows[0]["account"] = "Bank ••0002"
        rows[1]["date"] = "2026-02-02"
        rows[2]["credit"] = 12.01
        rows[2]["debit"] = 0
        rows[3]["raw_description"] = "Four unique"
        rows[4]["debit"] = 12.001
        rows[5]["review_status"] = "auto"
        rows[6]["category"] = "Missing option"
        var copy = rows[7]
        copy["transaction_id"] = "second"
        rows.append(copy)
        let matches = try DashboardEdits().reviewedMatches(from: source(payload, rows: rows),
                                                           edits: DashboardEdits(), in: payload)
        XCTAssertTrue(matches.isEmpty)
    }
}

extension ReviewedCategoryTests {
    func testTransferEditThenClearAfterReload() throws {
        let ledger = try example(["Out", "In"])
        var rows = try ledger.transactionRows()
        var edits = DashboardEdits()
        for i in rows.indices {
            rows[i]["kind"] = i == 0 ? "outgoing_transfer" : "incoming_transfer"
            rows[i]["direction"] = i == 0 ? "debit" : "credit"
            rows[i]["signed_amount"] = i == 0 ? -100 : 100
            rows[i]["credit"] = i == 0 ? 0 : 100
            rows[i]["debit"] = i == 0 ? 100 : 0
            let payload = try source(ledger, rows: rows)
            for category in ["Travel", "Uncategorised"] {
                _ = try edits.save(category, for: XCTUnwrap(rows[i]["transaction_id"] as? String),
                                   in: payload, allFromMerchant: false, forFuture: false)
                edits = try JSONDecoder().decode(DashboardEdits.self, from: JSONEncoder().encode(edits))
                let output = edits.applying(to: rows[i])
                XCTAssertEqual(output["category"] as? String, category)
                XCTAssertEqual(output["kind"] as? String, rows[i]["kind"] as? String)
                XCTAssertEqual(output["direction"] as? String, rows[i]["direction"] as? String)
                XCTAssertEqual(output["signed_amount"] as? Int, i == 0 ? -100 : 100)
            }
        }
    }
}
