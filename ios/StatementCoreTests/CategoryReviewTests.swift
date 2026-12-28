import XCTest
@testable import StatementCore

final class CategoryReviewTests: XCTestCase {
    private func payload(_ entries: [(String, Int64)], secondAccount: Bool = false) throws -> DashboardPayload {
        var ledger = Ledger()
        for id in secondAccount ? ["A", "B"] : ["A"] {
            var balance: Int64 = 50_000
            let rows = entries.map { name, amount in
                balance += amount
                return Transaction(date: "2026-04-01", description: name, cents: amount, balanceCents: balance)
            }
            _ = try ledger.add(Statement(accountID: id, accountLabel: id, start: "2026-04-01", end: "2026-04-30",
                                         openingCents: 50_000, closingCents: balance, transactions: rows))
        }
        return try DashboardPayload.local(ledger)
    }

    func testBusinessNumberValidation() {
        XCTAssertEqual(BusinessNumber.read("POS * Wren ABN: 51 824 753 556 AU"), "51824753556")
        XCTAssertEqual(BusinessNumber.read("A.B.N. 51-824-753-556"), "51824753556")
        for label in ["REF 51 824 753 556", "ABN 51824753555", "ABN 518247535569", "ABN 51824753556 ABN 51824753556"] {
            XCTAssertNil(BusinessNumber.read(label))
        }
    }

    func testQueueDistinguishesEvidenceFromUserApproval() throws {
        let report = try payload([("Salary deposit", 100), ("Wren Bistro", -10), ("Wren", -50), ("Coles", -44)])
        var edits = DashboardEdits()
        let review = try CategoryReview(report, edits: edits)
        XCTAssertEqual(review.items.map(\.tier), [.high, .check, .manual, .check])
        XCTAssertEqual(review.groups(by: .merchant).count, 3)
        let check = try XCTUnwrap(review.groups(by: .merchant).first { $0.first.category == "Groceries" })
        try edits.confirm("Groceries", group: check, order: .merchant, tier: nil, single: false, remember: false, in: report)
        let new = try CategoryReview(report, edits: edits)
        XCTAssertEqual(new.groups(by: .merchant).count, 2)
        XCTAssertEqual(new.groups(by: .merchant, tier: .confirmed).count, 1)
        XCTAssertThrowsError(try edits.confirm("Health", group: check, order: .merchant, tier: nil,
                                               single: false, remember: false, in: report))
    }

    func testABNSaveSpansAccountsButProtectsReviewsAndRefunds() throws {
        let report = try payload([("Wren ABN 51 824 753 556", -100), ("Bird ABN 51824753556", -300),
                                  ("Card purchase Wren ABN 51824753556", 100), ("Wren", -100)], secondAccount: true)
        var edits = DashboardEdits()
        let before = try report.transactionRows()
        let id = try XCTUnwrap(before.first?["transaction_id"] as? String)
        _ = try edits.save("Health", for: id, in: report, allFromMerchant: false, forFuture: false)
        let review = try CategoryReview(report, edits: edits)
        let business = try XCTUnwrap(review.groups(by: .abn).first { $0.first.isExpense && $0.first.abn != nil })
        XCTAssertEqual(business.items.count, 3)
        XCTAssertTrue(review.groups(by: .merchant).allSatisfy { $0.items.count <= 2 })
        XCTAssertTrue(review.groups(by: .abn).filter { !$0.first.isExpense }.allSatisfy { $0.items.count == 1 })
        try edits.confirm("Groceries", group: business, order: .abn, tier: nil, single: false, remember: true, in: report)
        let restored = try JSONDecoder().decode(DashboardEdits.self, from: JSONEncoder().encode(edits))
        let after = try CategoryReview(report, edits: restored)
        XCTAssertEqual(after.items.filter { $0.category == "Groceries" }.count, 3)
        XCTAssertEqual(after.items.first?.category, "Health")
        XCTAssertEqual(after.items.map(\.amount), review.items.map(\.amount))
        XCTAssertEqual(after.items.map(\.kind), review.items.map(\.kind))
        XCTAssertTrue(after.groups(by: .abn).allSatisfy { $0.id != business.id })
        var incoming = before[1]
        incoming["transaction_id"] = "later"
        incoming["edit_id"] = "later"
        incoming["raw_description"] = "New trading name ABN 51824753556"
        incoming["merchant_key"] = "new trading name"
        XCTAssertEqual(restored.applying(to: incoming)["category"] as? String, "Groceries")
        incoming["rule_account"] = "different"
        XCTAssertEqual(restored.applying(to: incoming)["category"] as? String, "Uncategorised")
    }

    func testDesktopABNWithoutMerchantKeyOnlySupportsABNRule() throws {
        let report = try payload([("Orchid ABN 51 824 753 556", -600)])
        var row = try XCTUnwrap(report.transactionRows().first)
        row.removeValue(forKey: "merchant_key")
        row["merchant"] = "Orchid"
        let review = try CategoryReview(rawRows: [row], names: report.categoryNames(), edits: DashboardEdits())
        let merchant = try XCTUnwrap(review.cards(in: .merchant).first)
        XCTAssertFalse(merchant.canRemember(in: .merchant))
        let business = try XCTUnwrap(review.cards(in: .abn).first)
        XCTAssertTrue(business.canRemember(in: .abn))
    }

    func testSplitAndSkipGenericNames() throws {
        let report = try payload([("SQ *Dawn Cafe", -100), ("DAWN CAFE", -500), ("PayPal", -12), ("PayPal", -22)])
        var edits = DashboardEdits()
        let queue = try CategoryReview(report, edits: edits).groups(by: .merchant)
        XCTAssertEqual(queue.count, 3)
        let dawn = try XCTUnwrap(queue.first { $0.items.count == 2 })
        try edits.confirm("Gifts", group: dawn, order: .merchant, tier: nil, single: true, remember: true, in: report)
        let next = try CategoryReview(report, edits: edits)
        XCTAssertEqual(next.items.filter { $0.tier == .confirmed }.count, 1)
        XCTAssertEqual(next.groups(by: .merchant).count, 3)
        var later = try XCTUnwrap(report.transactionRows().first)
        later["transaction_id"] = "next-payment"
        later["edit_id"] = "next-payment"
        XCTAssertEqual(edits.applying(to: later)["category"] as? String, later["category"] as? String)
    }
    func testOnlyUnanimousManualHistorySuggestsWithoutAssignment() throws {
        let report = try payload([("Small Wren", -123), ("Small Wren", -200), ("Small Wren", -501)], secondAccount: true)
        var edits = DashboardEdits()
        let ids = try report.transactionRows().compactMap { $0["transaction_id"] as? String }
        _ = try edits.save("Gifts", for: ids[0], in: report, allFromMerchant: false, forFuture: false)
        let first = try CategoryReview(report, edits: edits)
        XCTAssertEqual(first.items[1].suggestion, "Gifts")
        XCTAssertEqual(first.items[1].tier, .check)
        XCTAssertEqual(first.items[1].category, "Uncategorised")
        XCTAssertEqual(first.items[3].tier, .manual)
        _ = try edits.save("Travel", for: ids[1], in: report, allFromMerchant: false, forFuture: false)
        let conflict = try CategoryReview(report, edits: edits)
        XCTAssertNil(conflict.items[2].suggestion)
        XCTAssertEqual(conflict.items[2].tier, .manual)
    }

    func testUnprovenScoresAndImportedGuessesStayReviewable() {
        for source in ["unmatched", "imported_alias", "merchant_alias", "category_rule", "ai"] {
            XCTAssertEqual(CategoryReview.tier(status: "auto", category: "Health", suggestion: "Health",
                                               score: 0.99, source: source), .check)
        }
        XCTAssertEqual(CategoryReview.tier(status: "auto", category: "Health", suggestion: "Health",
                                           score: 0.95, source: "merchant_rule"), .high)
        XCTAssertEqual(CategoryReview.tier(status: "review", category: "Health", suggestion: "Health",
                                           score: 1, source: "statement"), .check)
    }

}

extension CategoryReviewTests {
    func testCodexExchangeIsMinimalAndStrict() throws {
        let session = try sampleSession(["Coles", "Private Person"])
        let group = try XCTUnwrap(session.groups.first { $0.first.merchant == "Coles" })
        let batch = session.makeBatch()
        XCTAssertEqual(batch.businesses.count, 1)
        let exchange = CodexExchange()
        let prompt = try exchange.request(batch)
        XCTAssertTrue(prompt.contains("51824753556"))
        for forbidden in ["Private Person", "Bistro", "2026-04", "3.21", group.first.id] {
            XCTAssertFalse(prompt.contains(forbidden))
        }
        let id = try XCTUnwrap(batch.businesses.first?.id)
        let row = """
        {"id":"\(id)","category":"Dining & Takeaway","confidence":"high","mixed":false,"explanation":"Restaurant","sources":["https://example.org"]}
        """
        let valid = """
        {"version":1,"batch":"\(batch.batch)","results":[\(row)]}
        """
        XCTAssertTrue(try exchange.validate(valid, for: batch)[0].bulkEligible)
        let url = "https://example.org"
        for wrapped in ["<\(url)>", "[\(url)](\(url))", "[Menu](\(url))", "  \(url)  "] {
            let result = try exchange.validate(valid.replacingOccurrences(of: url, with: wrapped), for: batch)[0]
            XCTAssertEqual(result.sources, [url])
            XCTAssertTrue(result.bulkEligible)
        }
        for unsafe in ["javascript:alert(1)", "http://example.org", "https://admin@example.org",
                       "https://example.org:443", "https://127.0.0.1", "https://host.LOCAL",
                       "https://example.org/bad–path", "https://example.org/%ZZ",
                       "[https://other.org](https://example.org)", "[Menu](https://x.internal)"] {
            let result = try exchange.validate(valid.replacingOccurrences(of: url, with: unsafe), for: batch)[0]
            XCTAssertTrue(result.sources.isEmpty, unsafe)
            XCTAssertEqual(result.omitted, 1)
            XCTAssertEqual(result.confidence, .low)
            XCTAssertFalse(result.bulkEligible)
        }
        XCTAssertThrowsError(try exchange.validate(valid.replacingOccurrences(of: "[\"https://example.org\"]", with: "[1]"), for: batch))
        XCTAssertThrowsError(try exchange.validate(valid, for: session.makeBatch()))
        for (old, new) in [(row, row + "," + row), ("Dining & Takeaway", "Income"), ("high","maybe"),
                           ("1,", "2,"),
                           (id.uuidString, UUID().uuidString), ("false", "false,\"mixed\":true"),
                           ("false", "false,\"extra\":0"), ("false", "1"), (row, "")] {
            XCTAssertThrowsError(try exchange.validate(valid.replacingOccurrences(of: old, with: new), for: batch))
        }
        XCTAssertThrowsError(try exchange.validate("{", for: batch))
    }

    func testBatchApprovalProtectsReviewsAndBalances() throws {
        let report = try payload([("Woolworths", -100), ("Woolworths", -50), ("Coles", -44), ("Salary deposit", 200)])
        var edits = DashboardEdits()
        let before = try CategoryReview(report, edits: edits)
        let session = MerchantSession(before)
        XCTAssertEqual(session.groups.count, 2)
        let group = try XCTUnwrap(session.groups.first { $0.items.count == 2 })
        let choices = [try XCTUnwrap(session.ids[group.id]): "Shopping"]
        let single = [group.first.id: "Health"]
        let split = try session.applying([:], payments: single, to: edits, in: report)
        let splitItems = try CategoryReview(report, edits: split).items
        XCTAssertEqual(splitItems.filter { $0.tier == .confirmed }.map(\.id), [group.first.id])
        XCTAssertEqual(splitItems.map(\.amount), before.items.map(\.amount))
        XCTAssertThrowsError(try session.applying(choices, payments: single, to: edits, in: report))
        XCTAssertThrowsError(try session.applying([:], payments: ["unknown":"Shopping"], to: edits, in: report))
        XCTAssertThrowsError(try session.applying([:], payments: single, to: split, in: report))
        let updated = try session.applying(choices, to: edits, in: report)
        let after = try CategoryReview(report, edits: updated)
        XCTAssertEqual(after.items.filter { $0.tier == .confirmed }.count, 2)
        XCTAssertEqual(after.items.map(\.amount), before.items.map(\.amount))
        XCTAssertEqual(after.items.map(\.id), before.items.map(\.id))
        XCTAssertEqual(after.items.reduce(0) { $0 + Int(($1.amount * 100).rounded()) }, 6)
        try edits.confirm("Health", group: group, order: .merchant, tier: nil, single: true, remember: false, in: report)
        XCTAssertThrowsError(try session.applying(choices, to: edits, in: report))
        XCTAssertFalse(try MerchantSession(CategoryReview(report, edits: edits)).groups.contains { $0.id == group.id })
        var rows = try report.transactionRows()
        for index in rows.indices { rows[index]["edit_id"] = "collision" }
        let corrupt = DashboardPayload(transactions: try JSONSerialization.data(withJSONObject: rows),
            statements: report.statements, categories: report.categories, netWorth: report.netWorth, generatedAt: Date())
        XCTAssertThrowsError(try session.applying(choices, to: DashboardEdits(), in: corrupt))
        XCTAssertTrue(try CategoryReview(report, edits: edits).items.contains { $0.category == "Health" })
    }
}


extension CategoryReviewTests {
    private func sampleSession(_ merchants: [String]) throws -> MerchantSession {
        let rows: [[String: Any]] = merchants.enumerated().map { index, name in
            ["merchant": name, "transaction_id": "secret-\(index)", "merchant_key": name,
             "raw_description": "Bistro ABN 51824753556", "kind": "expense", "signed_amount": -3.21,
             "review_status": "review", "category": "Uncategorised"]
        }
        return try MerchantSession(CategoryReview(rawRows: rows, names: DashboardPayload.deviceCategories, edits: DashboardEdits()))
    }

    func testAdviceResumeAndMembership() throws {
        let names = Array(MerchantSession.brands.prefix(45))
        let first = try sampleSession(names)
        let batch = first.makeBatch(resuming: true)
        let answers = batch.businesses.prefix(16).map {
            MerchantAnswer(id: $0.id, category: "Shopping", confidence: .low, mixed: true,
                           explanation: "Mixed", sources: [], omitted: 1)
        }
        var advice = MerchantAdvice()
        advice.record(answers, session: first)
        let rejected = try XCTUnwrap(first.groups.first { first.ids[$0.id] == answers[0].id })
        advice.decline(rejected, true)
        advice = try JSONDecoder().decode(MerchantAdvice.self, from: JSONEncoder().encode(advice))
        var resumed = try sampleSession(names)
        resumed.resume(from: first)
        XCTAssertTrue(advice.declined(rejected))
        let cached = advice.restored(in: resumed)
        XCTAssertEqual(cached.count, 16)
        XCTAssertTrue(cached.allSatisfy { !$0.bulkEligible && $0.omitted == 1 })
        let rest = resumed.makeBatch(resuming: true).remaining(after: cached)
        XCTAssertEqual(rest.batch, batch.batch)
        XCTAssertEqual(Set(rest.businesses.map(\.id)), Set(batch.businesses.dropFirst(16).map(\.id)))
        let changedName = batch.businesses[0].name
        var changed = try sampleSession(names + [changedName])
        changed.resume(from: resumed)
        XCTAssertFalse(changed.groups.contains(where: advice.declined))
        XCTAssertEqual(advice.restored(in: changed).count, 15)
        XCTAssertFalse(changed.ids.values.contains(answers[0].id))
    }

    func testAutomaticBatchSizesAndPartialReplies() throws {
        let generic = try payload([("Uber", -11), ("Uber", -13)])
        XCTAssertTrue(try MerchantSession(CategoryReview(generic, edits: DashboardEdits())).makeBatch().businesses.isEmpty)
        for count in [0, 1, 2, 16, 45, Set(MerchantSession.brands.map { $0.lowercased() }).count] {
            let session = try sampleSession(Array(Set(MerchantSession.brands.map { $0.lowercased() }).sorted().prefix(count)) + ["Jane Citizen", "Coles 12345"])
            let batch = session.makeBatch()
            XCTAssertEqual(batch.businesses.count, count)
            XCTAssertEqual(session.pendingCount - count, 2)
            guard count > 1 else { continue }
            let first = batch.businesses[0]
            let reply = """
            {"version":1,"batch":"\(batch.batch)","results":[{"id":"\(first.id)","confidence":"high","category":"Shopping","mixed":true,"explanation":"Several uses","sources":["https://example.org"]}]}
            """
            XCTAssertFalse(try CodexExchange().validate(reply, for: batch)[0].bulkEligible)
            let rest = MerchantBatch(batch: batch.batch, categories: batch.categories, businesses: Array(batch.businesses.dropFirst()))
            XCTAssertThrowsError(try CodexExchange().validate(reply, for: rest))
        }
    }
}

extension CategoryReviewTests {
    func testDotReplyTypography() throws {
        let batch = try sampleSession(Array(MerchantSession.brands.prefix(18))).makeBatch()
        let rows = batch.businesses.map { business in
            """
            {"id":"\(business.id)","category":"Shopping","confidence":"high","mixed":false,"explanation":"Public menu","sources":["https://www.dominos.com.au/menu/"]}
            """
        }.joined(separator: ",")
        let plain = """
        {"version":1,"batch":"\(batch.batch)","results":[\(rows)]}
        """
        func read(_ input: String) throws -> [MerchantAnswer] {
            try CodexExchange().validate(input, for: batch)
        }
        XCTAssertEqual(try read(plain).count, 18)
        let curly = plain.replacingOccurrences(of: #""([^"]*)""#, with: "“$1”", options: .regularExpression)
        XCTAssertEqual(try read(curly).count, 18)
        XCTAssertEqual(try read("```json\r\n" + curly + "\r\n```").count, 18)
        let separator = plain.replacingOccurrences(of: "Public menu", with: "A\u{2028}B")
        XCTAssertEqual(try read("```json\n" + separator + "\n```").first?.explanation, "A\u{2028}B")
        let entity = curly.replacingOccurrences(of: "Shopping", with: "Dining &amp; Takeaway")
            .replacingOccurrences(of: "Public menu", with: "Food &amp; drink")
        XCTAssertEqual(try read(entity).first?.category, "Dining & Takeaway")
        XCTAssertEqual(try read(entity).first?.explanation, "Food &amp; drink")
        XCTAssertThrowsError(try read(entity.replacingOccurrences(of: "&amp;", with: "&amp;amp;")))
        let detail = #"She said “hello” and \"yes\"."#
        let preserved = plain.replacingOccurrences(of: "Public menu", with: detail)
        XCTAssertEqual(try read(preserved).first?.explanation, #"She said “hello” and "yes"."#)
        XCTAssertEqual(try read(preserved.replacingOccurrences(of: "\"batch\"", with: "“batch”")).first?.explanation,
                       #"She said “hello” and "yes"."#)
        let stale = plain.replacingOccurrences(of: batch.batch.uuidString, with: UUID().uuidString)
        let other = plain.replacingOccurrences(of: "Shopping", with: "Health")
        let quoted = plain.replacingOccurrences(of: "Public menu", with: #"Menu } \" { \\ }"#)
        let preface = "Here's an example.\n```json\n{\"example\":{\"x\":1}}\n```\nResults\n```json\n"
        XCTAssertEqual(try read(preface + quoted + "\n```\nAll done.").count, 18)
        XCTAssertEqual(try read(stale + "\nActual results\n" + entity + " end").count, 18)
        XCTAssertEqual(try read("text\n" + plain + " prose").count, 18)
        XCTAssertThrowsError(try read(plain + "\n" + other)) { error in
            XCTAssertEqual(error as? MerchantBatch.Failure, .ambiguous)
        }
        XCTAssertEqual(try read("[link](url) {\"sample\":1,} " + plain).count, 18)
        for bad in ["[" + plain + "]", "[" + plain, plain + "}", "No results", "{\"wrapper\":" + plain + "}", stale, plain + "\n" + plain, String(curly.dropLast()),
                    curly.replacingOccurrences(of: "“batch”", with: "“batch\""),
                    curly.replacingOccurrences(of: "“version”:1", with: "“version”:1,“version”:1"),
                    curly.replacingOccurrences(of: "Shopping", with: "Income"),
                    curly.replacingOccurrences(of: "false", with: "0"),
                    curly.replacingOccurrences(of: "]}", with: "],}"),
                    curly.replacingOccurrences(of: batch.batch.uuidString, with: UUID().uuidString)] {
            XCTAssertThrowsError(try read(bad))
        }
    }
}
