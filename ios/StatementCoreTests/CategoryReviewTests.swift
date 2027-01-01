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
    private func sampleSession(_ merchants: [String], automatic: Bool = false) throws -> MerchantSession {
        let rows: [[String: Any]] = merchants.enumerated().map { index, name in
            ["merchant": name, "transaction_id": "secret-\(index)", "merchant_key": name,
             "raw_description": name + " ABN 51824753556", "kind": "expense", "signed_amount": -3.21,
             "review_status": "review", "category": "Uncategorised"]
        }
        return try MerchantSession(CategoryReview(rawRows: rows, names: DashboardPayload.deviceCategories, edits: DashboardEdits()), automatic: automatic)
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

extension CategoryReviewTests {
    func testAutomaticScaleAndProtection() throws {
        let publicNames = ["KFC","Hoyts","SkyBus","Decathlon","Bunnings","Klook","Opal","Breadtop","Miniso",
                           "Amcal","Big W","Kmart","Telstra","Optus","IKEA","Myer","Netflix"]
        let names = publicNames + (0..<1145).map { "Private Person \($0)" }
        let session = try sampleSession(names)
        XCTAssertEqual(session.pendingCount, 1162)
        XCTAssertEqual(session.makeBatch().businesses.count, 17)
        XCTAssertEqual(session.excluded.count, 1145)
        var run = AutomaticReview(session, cache: MerchantAdvice())
        XCTAssertEqual(run.choices.count, 3)
        XCTAssertEqual(session.pendingCount - run.choices.count, 1159)
        XCTAssertEqual(run.request.businesses.count, 14)
        let prompt = try run.request.compactPrompt()
        for secret in ["Private", "secret-", "Bistro", "3.21", "transaction_id", "raw_description"] {
            XCTAssertFalse(prompt.contains(secret))
        }
        let first = try XCTUnwrap(run.request.businesses.first { $0.name == "Netflix" })
        let id = MerchantBatch.short(first.id)
        let row = #"["\#(id)","Entertainment",90,false,"Streaming","https://www.netflix.com"]"#
        let valid = #"{"version":2,"batch":"\#(run.request.batch)","results":[\#(row)]}"#
        for bad in [valid.replacingOccurrences(of: row, with: row + "," + row),
                    valid.replacingOccurrences(of: id, with: "foreign"),
                    valid.replacingOccurrences(of: run.request.batch.uuidString, with: UUID().uuidString),
                    valid.replacingOccurrences(of: "Entertainment", with: "Investments"),
                    valid.replacingOccurrences(of: "90", with: "101"),
                    valid.replacingOccurrences(of: ",90,", with: ",true,"),
                    valid.replacingOccurrences(of: "false", with: "0"), valid + valid, String(valid.dropLast())] {
            var copy = run
            XCTAssertThrowsError(try copy.receive(bad))
            XCTAssertEqual(copy.choices.count, 3)
        }
        for uncertain in [valid.replacingOccurrences(of: ",90,", with: ",89,"),
                          valid.replacingOccurrences(of: "false", with: "true"),
                          valid.replacingOccurrences(of: "www.netflix.com", with: "netflix.com.other.org"),
                          valid.replacingOccurrences(of: "https:", with: "http:")] {
            var copy = run
            _ = try copy.receive(uncertain)
            XCTAssertEqual(copy.choices.count, 3)
            XCTAssertEqual(copy.held.count, 1)
        }
        let answers = try run.receive("Here is the result\n```json\n" + valid + "\n```\nCheck the rest.")
        XCTAssertEqual(run.choices.count, 4)
        XCTAssertEqual(run.request.businesses.count, 13)
        XCTAssertThrowsError(try run.receive(valid))
        var cache = MerchantAdvice()
        cache.record(answers, session: session)
        let expanded = AutomaticReview(try sampleSession(names + ["Netflix"]), cache: cache)
        XCTAssertEqual(expanded.held.count, 1)
        XCTAssertEqual(expanded.choices.count, 3)
        XCTAssertFalse(expanded.request.businesses.contains { $0.name == "Netflix" })
    }

    func testAutomaticPaymentsAndUndo() throws {
        let entries: [(String, Int64)] = [("KFC",-20),("KFC",-21),("Hoyts",-22),("Bunnings",-23),
                                          ("Netflix",-24),("Netflix",-25),("KFC refund",20),
                                          ("Transfer KFC",-11),("ATM withdrawal",-12),("IBKR",-13)]
        let report = try payload(entries)
        let baseline = DashboardEdits()
        let original = try CategoryReview(report, edits: baseline)
        let session = MerchantSession(original, automatic: true)
        var run = AutomaticReview(session, cache: MerchantAdvice())
        XCTAssertEqual(run.choices.count, 2)
        XCTAssertEqual(run.payments, 3)
        let target = try XCTUnwrap(run.request.businesses.first { $0.name == "Netflix" })
        let mixed = try XCTUnwrap(run.request.businesses.first { $0.name == "Bunnings" })
        _ = try run.receive("""
        {"version":2,"batch":"\(run.request.batch)","results":[
        ["\(MerchantBatch.short(target.id))","Entertainment",90,false,"Streaming","https://netflix.com"],
        ["\(MerchantBatch.short(mixed.id))","Shopping",99,false,"Broad retail","https://bunnings.com.au"]]}
        """)
        XCTAssertEqual(run.payments, 5)
        XCTAssertEqual(run.held.count, 1)
        var current = try session.applying(run.choices, assisted: true, to: baseline, in: report)
        let updated = try CategoryReview(report, edits: current)
        XCTAssertEqual(updated.items.filter { $0.source == "assisted_review" }.count, 5)
        XCTAssertEqual(original.items.map(\.amount), updated.items.map(\.amount))
        XCTAssertEqual(original.items.map(\.id), updated.items.map(\.id))
        XCTAssertThrowsError(try session.applying(run.choices, assisted: true, to: current, in: report))
        var changed = entries
        changed[0].1 -= 1
        XCTAssertThrowsError(try session.applying(run.choices, assisted: true, to: baseline, in: payload(changed)))
        current = baseline
        XCTAssertEqual(try CategoryReview(report, edits: current).items, original.items)
        let unsafe = try payload([("KFC gift card",-10),("Qantas points",-5),("Hoyts refunded",-8),
                                  ("Starbucks transfer",-10),("Netflix voucher",-10),("KFC Alice",-6)])
        let blocked = AutomaticReview(try MerchantSession(CategoryReview(unsafe, edits: baseline), automatic: true), cache: MerchantAdvice())
        XCTAssertTrue(blocked.choices.isEmpty)
        var revised = try MerchantSession(CategoryReview(payload(changed), edits: baseline), automatic: true)
        revised.resume(from: session)
        let kfc = try XCTUnwrap(session.groups.first { $0.first.merchant == "KFC" })
        XCTAssertNotEqual(revised.ids[kfc.id], session.ids[kfc.id])
        let global = AutomaticReview(try sampleSession(["東京メトロ","肯德基","Lufthansa","ユニクロ","SNCF"]), cache: MerchantAdvice())
        XCTAssertEqual(global.payments, 3)
        XCTAssertEqual(Set(global.request.businesses.map(\.name)), ["ユニクロ","SNCF"])
    }
}

extension CategoryReviewTests {
    func testEntireRemainingQueueAcrossOneOperation() throws {
        let names = ["KFC","Hoyts","SkyBus"] + Array(repeating: "Netflix", count: 1000)
            + Array(repeating: "Spotify", count: 150) + Array(repeating: "Bunnings", count: 9)
        let rows: [[String: Any]] = names.enumerated().map { n, name in
            ["transaction_id":"private-\(n)", "merchant_key":"branch-\(n)", "merchant":name,
             "raw_description":name, "account":"Private account", "signed_amount":-3.21,
             "date":"2026-02-01", "category":"Uncategorised", "kind":"expense", "review_status":"review"]
        }
        let data = try JSONSerialization.data(withJSONObject: rows)
        let report = DashboardPayload(transactions: data, statements: Data(), categories:
            try JSONSerialization.data(withJSONObject: DashboardPayload.deviceCategories), netWorth: Data(), generatedAt: Date())
        let undo = DashboardEdits()
        let original = try CategoryReview(report, edits: undo)
        let session = MerchantSession(original, automatic: true)
        var run = AutomaticReview(session, cache: MerchantAdvice())
        XCTAssertEqual(session.pendingCount, 1162)
        let local = try session.applying(run.choices, assisted: true, to: undo, in: report)
        let pending = try CategoryReview(report, edits: local)
        XCTAssertEqual(pending.groups(by: .merchant).count, 1159)
        XCTAssertEqual(run.unanswered, 1159)
        let prompt = try run.request.compactPrompt()
        for secret in ["private-", "branch-", "account", "3.21", "2026-02"] { XCTAssertFalse(prompt.contains(secret)) }
        XCTAssertEqual(run.request.businesses.count, 3)
        let netflix = try XCTUnwrap(run.request.businesses.first { $0.name == "Netflix" })
        let id = MerchantBatch.short(netflix.id)
        let json = """
        {"version":2,"batch":"\(run.request.batch)","results":[["\(id)","Entertainment",90,false,"Streaming","https://netflix.com"]]}
        """
        var modified = rows
        modified[999]["signed_amount"] = -19.0
        var changed = MerchantSession(try CategoryReview(rawRows: modified, names: original.categories, edits: local), automatic: true)
        changed.resume(from: session)
        var stale = AutomaticReview(changed, cache: MerchantAdvice())
        XCTAssertThrowsError(try stale.receive(json))
        let answers = try run.receive(json)
        XCTAssertEqual(answers.count, 1000)
        XCTAssertEqual(run.unanswered, 159)
        XCTAssertFalse(try run.request.compactPrompt().contains("Netflix"))
        let rest = run.request.businesses.map { b in
            let mixed = b.name == "Bunnings"
            return #"["\#(MerchantBatch.short(b.id))","\#(mixed ? "Shopping" : "Entertainment")",\#(mixed ? 99 : 89),\#(mixed),"Check","https://example.org"]"#
        }
        _ = try run.receive(#"{"version":2,"batch":"\#(run.request.batch)","results":[\#(rest.joined(separator: ","))]}"#)
        XCTAssertEqual(run.held.count, 159)
        XCTAssertEqual(run.unanswered, 0)
        var current = try session.applying(run.choices, assisted: true, to: undo, in: report)
        let final = try CategoryReview(report, edits: current)
        XCTAssertEqual(final.groups(by: .merchant).count, 159)
        XCTAssertEqual(final.items.map(\.amount),original.items.map(\.amount))
        XCTAssertEqual(final.items.map(\.id),original.items.map(\.id))
        current = undo
        XCTAssertEqual(try CategoryReview(report, edits: current).items, original.items)
    }
}

extension CategoryReviewTests {
    func testWorldwidePublicTradingNames() throws {
        let names = ["Silverfern Cinema", "Lumière Café", "青空商店", "Jane Citizen", "Private Person",
                     "Example Shop 0422333444", "Main Cafe 5 King Street", "Card 4111111111111111",
                     "Payment transfer", "Jane@example.org", "12/02/26 Cinema", "Unrelated Markets"]
        let session = try sampleSession(names, automatic: true)
        var run = AutomaticReview(session, cache: MerchantAdvice())
        XCTAssertEqual(Set(run.request.businesses.map(\.name)), ["Silverfern Cinema","Lumière Café","青空商店","Unrelated Markets"])
        let first = try XCTUnwrap(run.request.businesses.first { $0.name == "Silverfern Cinema" })
        let result = """
        {"version":2,"batch":"\(run.request.batch)","results":[["\(MerchantBatch.short(first.id))","Entertainment",90,false,"Cinema tickets","https://silverfern.com/movies"]]}
        """
        _ = try run.receive(result)
        XCTAssertEqual(run.payments, 1)
    }
}

extension CategoryReviewTests {
    func testPublicIdentityVetoesAndLabelConsent() throws {
        for name in ["Jane Park", "David Bakers", "Anna Bar", "Sam Service", "Jane Cafe Transfer", "振込カフェ"] {
            XCTAssertNil(MerchantSession.tradingName(name), name)
        }
        let cases = ["Netflix Ltd":"netflix.com","Netflix":"netflix.com","Bunnings Hardware":"bunnings.com.au","Amazon Store":"amazon.com",
                     "Orion Cafe":"orion.com","Orion Pharmacy":"orion.com","Vega Cinema":"vega.com"]
        let session = try sampleSession(Array(cases.keys) + ["Withheld Cafe","Jane Park"], automatic: true)
        var run = AutomaticReview(session, cache: MerchantAdvice())
        let off = try XCTUnwrap(run.labels.first { $0.name == "Withheld Cafe" })
        run.exclude([off.id])
        let prompt = try run.request.compactPrompt()
        XCTAssertFalse(prompt.contains("Withheld"))
        XCTAssertFalse(prompt.contains(MerchantBatch.short(off.id)))
        XCTAssertFalse(prompt.contains("Jane"))
        XCTAssertEqual(run.request.businesses.count, cases.count)
        let rows: [[Any]] = run.request.businesses.map { business in
            [MerchantBatch.short(business.id), business.name == "Vega Cinema" ? "Entertainment" : "Health",
             99,false,"Public site","https://" + cases[business.name]!]
        }
        let json = try JSONSerialization.data(withJSONObject: ["version":2,"batch":run.request.batch.uuidString,"results":rows])
        _ = try run.receive(String(decoding: json, as: UTF8.self))
        XCTAssertEqual(run.payments, 1)
        XCTAssertEqual(run.choices.values.first, "Entertainment")
        XCTAssertEqual(run.held.count, 6)
        XCTAssertEqual(run.payments + run.held.count + run.unansweredPayments + run.localPayments, run.pendingPayments)
        XCTAssertEqual(run.localPayments, 2)
    }

    func testPartialTicketRoundTripAndUndo() throws {
        let source = try payload([("Vega Cinema",-199),("Vega Cinema",-250),("Bunnings",-110),("Jane Park",-150)])
        let clean = DashboardEdits()
        let initial = try CategoryReview(source, edits: clean)
        var run = AutomaticReview(MerchantSession(initial, automatic: true), cache: MerchantAdvice())
        let first = try XCTUnwrap(run.request.businesses.first { $0.name == "Vega Cinema" })
        let reply = """
        {"version":2,"batch":"\(run.request.batch)","results":[["\(MerchantBatch.short(first.id))","Entertainment",90,false,"Tickets","https://vega.com"]]}
        """
        _ = try run.receive(reply)
        XCTAssertEqual(run.payments, 2)
        var edits = try run.session.applying(run.choices, assisted: true, to: clean, in: source)
        edits.reviewTicket = try ReviewTicket(run)
        let snapshot = try JSONDecoder().decode(DashboardEdits.self, from: JSONEncoder().encode(edits))
        let restored = try CategoryReview(source, edits: snapshot.undoReview(in: source))
        XCTAssertEqual(restored.items, initial.items)
        let ticket = try XCTUnwrap(snapshot.reviewTicket)
        var resumed = try ticket.resume(in: restored)
        XCTAssertEqual(resumed.request, run.request)
        XCTAssertEqual(resumed.request.businesses.map(\.name), ["Bunnings"])
        XCTAssertThrowsError(try resumed.receive(reply))
        XCTAssertThrowsError(try ticket.resume(in: CategoryReview(source, edits: snapshot)))
        let corrected = try XCTUnwrap(ticket.applied.keys.first)
        _ = try edits.save("Entertainment", for: corrected, in: source, allFromMerchant: false, forFuture: false)
        let after = try CategoryReview(source, edits: edits.undoReview(in: source))
        XCTAssertEqual(after.items.filter { $0.tier == .confirmed }.map(\.id), [corrected])
    }
}
