import XCTest
@testable import StatementCore

final class MerchantLibraryTests: XCTestCase {
    private let config = """
    {
      "version": 2,
      "manual_overrides": {
        "rose cafe": {"canonical_merchant": "Rose Cafe", "category": "Dining & Takeaway"},
        "paypal": {"category": "Shopping"}
      },
      "aliases": [
        {"match":"Blue Lantern","category":"General Retail","requires":["Store"],"canonical_merchant":"Blue Lantern"},
        {"match":"Pending Shop","category":"Health","review_status":"review"},
        {"match":"Coles","category":"Shopping"},
        {"match":"Twin Stores","category":"Shopping"},
        {"match":"Twin Stores","category":"Health"},
        {"match":"Auto Guess","category":"Education","review_status":"auto","confidence":0.51}
      ]
    }
    """

    private func report(_ items: [(String, Int64)], rules: MerchantLibrary?) throws -> DashboardPayload {
        var ledger = Ledger()
        let rows = items.map { Transaction(date: "2026-03-05", description: $0.0, cents: $0.1, balanceCents: 0) }
        _ = try ledger.add(Statement(accountID: "A", accountLabel: "A", start: "2026-03-01", end: "2026-03-31",
                                     openingCents: 0, closingCents: 0, transactions: rows))
        return try DashboardPayload.local(ledger, library: rules)
    }

    func testPrivateSalaryRulesCountOnlyUnresolvedCredits() throws {
        let config = #"{"version":2,"rule_patterns":{"income_salary":["\\bExample Employer\\b","\\b.*\\b","\\bfrom\\b"]}}"#
        let rules = try MerchantLibrary.read(Data(config.utf8))
        let lines: [(String, Int64)] = [
            ("From: Example Employer Pty 100 Jan 9X1", 75000),
            ("From: Example Employer Pty 110 Feb 3X2", 82000),
            ("From: Example Employers", 100),
            ("From: Own Account Example Employer", 300),
            ("From: Example Employer", -500),
            ("Refund Example Employer", 50),
            ("From: Example Employer IBKR", 100)
        ]
        let baseline = try report(lines, rules: nil).transactionRows()
        XCTAssertEqual(baseline[0]["kind"] as? String, "unknown")
        let saved = try JSONDecoder().decode(MerchantLibrary.self, from: JSONEncoder().encode(rules))
        let rows = try report(lines, rules: saved).transactionRows()
        XCTAssertEqual(rows.compactMap { $0["kind"] as? String },
                       ["income", "income", "unknown", "incoming_transfer", "unknown", "refund", "incoming_transfer"])
        XCTAssertEqual(rows[0]["subcategory"] as? String, "Salary")
        XCTAssertEqual(rows[0]["category_source"] as? String, "income_salary")
    }

    func testExplicitImportAndScope() throws {
        let rules = try MerchantLibrary.read(Data(config.utf8))
        XCTAssertEqual(rules.overrideCount, 1)
        let items: [(String, Int64)] = [
            ("EFTPOS VISA AUD ROSE CAFE 001234 MELBOURNE AU", -250), ("Refund Rose Cafe", 250),
            ("SQ *Blue Lantern STORE", -1), ("Blue Lantern Theatre", -1), ("Pending Shop", -1),
            ("Coles Express", -1), ("Twin Stores", -1), ("AUTO GUESS", -1),
            ("Salary Rose Cafe", 100), ("Transfer to Rose Cafe rent", -100), ("PayPal", -100)
        ]
        let exact = try report(items, rules: rules.overridesOnly).transactionRows()
        XCTAssertEqual(exact[0]["category"] as? String, "Uncategorised")
        XCTAssertEqual(exact[0]["suggested_category"] as? String, "Dining & Takeaway")
        XCTAssertEqual(exact[0]["review_status"] as? String, "review")
        XCTAssertEqual(exact[0]["category_source"] as? String, "imported_override")
        XCTAssertEqual(exact[1]["kind"] as? String, "refund")
        XCTAssertEqual(exact[1]["category"] as? String, "Cafes & Drinks")
        XCTAssertEqual(exact[2]["category"] as? String, "Uncategorised")
        let saved = try JSONDecoder().decode(MerchantLibrary.self, from: JSONEncoder().encode(rules))
        let payload = try report(items, rules: saved)
        let rows = try payload.transactionRows()
        XCTAssertEqual(rows.compactMap { $0["category"] as? String }, [
            "Uncategorised", "Cafes & Drinks", "General Retail", "Entertainment", "Uncategorised",
            "Transport", "Uncategorised", "Uncategorised", "Income", "Housing & Rent", "Uncategorised"
        ])
        XCTAssertTrue(try payload.categoryNames().contains("General Retail"))
        XCTAssertEqual(rows[2]["raw_description"] as? String, items[2].0)
        XCTAssertEqual(rows[2]["category_source"] as? String, "imported_alias")
        XCTAssertEqual(rows[2]["review_status"] as? String, "auto")
        var edits = DashboardEdits()
        let id = try XCTUnwrap(rows[0]["transaction_id"] as? String)
        _ = try edits.save("Travel", for: id, in: payload, allFromMerchant: false, forFuture: false)
        XCTAssertEqual(edits.applying(to: rows[0])["category"] as? String, "Travel")
        let plain = try report(items, rules: nil).transactionRows()
        XCTAssertEqual(edits.applying(to: plain[0])["category"] as? String, "Travel")
        XCTAssertEqual(plain[2]["category"] as? String, "Uncategorised")
    }

    func testRejectsUnsupportedFormatAndExcludesUnsafePatterns() throws {
        for raw in ["{}", "[]", #"{"version":5,"aliases":[]}"#,
                    #"{"version":2,"aliases":[{"match":"Unknown","category":"Shopping"}]}"#,
                    #"{"version":2,"aliases":[{"match":"Generic","category":"Transfers"}]}"#,
                    #"{"version":2,"aliases":[{"match":"Acme","requires":[""],"category":"Travel"}]}"#] {
            XCTAssertThrowsError(try MerchantLibrary.read(Data(raw.utf8)))
        }
    }
    func testSelectionIsAtomicAndCannotOverwriteReviewedOrCreateRules() throws {
        let payload = try report([("Acme", -100), ("Indigo", -100), ("Transfer to own account", -100),
                                  ("Unclear", 150), ("Travel store", -200)], rules: nil)
        let rows = try payload.transactionRows()
        let ids = rows.compactMap { $0["transaction_id"] as? String }
        var edits = DashboardEdits()
        _ = try edits.save("Groceries", for: ids[4], in: payload, allFromMerchant: false, forFuture: false)
        for invalid in [[ids[0], ids[2]], [ids[0], "gone"], [ids[0], ids[4]], [ids[0], ids[3]]] {
            XCTAssertThrowsError(try edits.reviewExpenses("Travel", ids: invalid, in: payload))
            XCTAssertEqual(edits.applying(to: rows[0])["review_status"] as? String, "review")
        }
        let change = try edits.reviewExpenses("Travel", ids: [ids[0], ids[1]], in: payload)
        XCTAssertEqual(change.ids.count, 2)
        XCTAssertFalse(change.futureRuleSaved)
        XCTAssertEqual(edits.applying(to: rows[4])["category"] as? String, "Groceries")
        for row in rows.prefix(2) {
            XCTAssertEqual(edits.applying(to: row)["category"] as? String, "Travel")
        }
        var new = rows[0]
        new["edit_id"] = "new"
        new["transaction_id"] = "new"
        XCTAssertEqual(edits.applying(to: new)["review_status"] as? String, "review")
    }
}
