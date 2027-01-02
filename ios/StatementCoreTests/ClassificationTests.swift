import XCTest
@testable import StatementCore

final class ClassificationTests: XCTestCase {
    private func statement(_ values: [(String, Int64)], account: String = "A", end: String = "2026-01-15") -> Statement {
        var balance: Int64 = 10000
        let rows = values.map { name, cents in
            balance += cents
            return Transaction(date: "2026-01-01", description: name, cents: cents, balanceCents: balance)
        }
        return Statement(accountID: account, accountLabel: account, start: "2026-01-01", end: end,
                         openingCents: 10000, closingCents: balance, transactions: rows)
    }

    func testDirectionAndBoundaries() throws {
        let values: [(String, Int64)] = [
            ("Transfer to Landlord rent", -100), ("Transfer from Employer salary", 100),
            ("Card refund Coles", 100), ("PERSONAL TRAINING", -100),
            ("Card repayment", -100), ("Transfer to IBKR", -100),
            ("PAYPAL *UBER EATS", -100), ("Uber trip", -100),
            ("Uber", -100), ("Interest paid", 100), ("Foreign transaction fee", -100),
            ("SQ *North Coffee", -100), ("UNKNOWN", 100)
        ]
        var ledger = Ledger()
        let original = statement(values)
        _ = try ledger.add(original)
        let rows = try DashboardPayload.local(ledger).transactionRows()
        XCTAssertEqual(rows.compactMap { $0["category"] as? String }, [
            "Housing & Rent", "Income", "Groceries", "Uncategorised", "Transfers", "Investments",
            "Dining & Takeaway", "Transport", "Uncategorised", "Income", "Government & Fees",
            "Cafes & Drinks", "Uncategorised"
        ])
        XCTAssertEqual(rows[2]["kind"] as? String, "refund")
        XCTAssertEqual(rows[12]["review_status"] as? String, "review")
        XCTAssertEqual(rows.compactMap { $0["raw_description"] as? String }, values.map { $0.0 })
        XCTAssertEqual(ledger.statements, [original])
    }

    func testSyntheticBenchmark() throws {
        // A leading + marks a credit. Unknowns are expected abstentions.
        let examples: [(String, [String])] = [
            ("Groceries", ["WOOLWORTHS 331 NSW", "EFTPOS VISA AUD ALDI 123456", "COLES LOCAL", "Neighbourhood Grocer"]),
            ("Dining & Takeaway", ["UBER * EATS SYDNEY", "DOORDASH*BURGER", "RIVER RESTAURANT", "KFC 1701"]),
            ("Transport", ["Uber Trip AU", "MYKI TOP UP", "PTV MELBOURNE", "COLES EXPRESS 44"]),
            ("Cafes & Drinks", ["SQ *Café Luna", "COFFEE CLUB"]),
            ("Housing & Rent", ["Transfer to agent RENT", "RTP rent 125"]),
            ("Income", ["+TRANSFER FROM EMPLOYER SALARY", "+Credit Interest", "+2% Cashback", "+PAYROLL ACME"]),
            ("Transfers", ["CREDIT CARD REPAYMENT", "+PAYMENT RECEIVED THANK YOU", "Transfer to own account", "+From: Savings"]),
            ("Investments", ["TRANSFER TO BETASHARES DIRECT", "IBKR FUNDING"]),
            ("Health", ["CHEMIST WAREHOUSE", "AMCAL PHARMACY"]),
            ("Shopping", ["BUNNINGS WAREHOUSE", "PAYPAL *JB HI FI"]),
            ("Entertainment", ["NETFLIX.COM"]),
            ("Utilities", ["TELSTRA BILL"]),
            ("Government & Fees", ["MONTHLY ACCOUNT FEE", "INTERNATIONAL TRANSACTION FEE"]),
            ("Uncategorised", ["TRAINING COURSES", "ACME 1099", "+MYSTERY 33", "UBER"]),
            ("Groceries", ["+EFTPOS REFUND COLES"]),
            ("Transport", ["+REVERSAL UBER TRIP"]),
        ]
        let cases = examples.flatMap { category, names in names.map { ($0, category) } }
        XCTAssertEqual(cases.count, 40)
        let input: [(String, Int64)] = cases.map { name, _ in
            name.hasPrefix("+") ? (String(name.dropFirst()), 100) : (name, -100)
        }
        var ledger = Ledger()
        _ = try ledger.add(statement(input))
        let rows = try DashboardPayload.local(ledger).transactionRows()
        XCTAssertEqual(rows.count, cases.count)
        for (row, expected) in zip(rows, cases) {
            XCTAssertEqual(row["category"] as? String, expected.1, expected.0)
            XCTAssertEqual(row["review_status"] as? String, expected.1 == "Uncategorised" ? "review" : "auto", expected.0)
        }
    }

    func testTransferReferencesRequireACompleteUnambiguousToken() throws {
        var ledger = Ledger()
        _ = try ledger.add(statement([
            ("Transfer ref 123456-A", -25),
            ("Transfer ref 234567/01", -30),
            ("Transfer ref 345678 trace 999999", -40),
            ("Transfer ref: 456789", -50)
        ]))
        _ = try ledger.add(statement([
            ("OSKO ref 123456-B", 25),
            ("OSKO ref 234567", 30),
            ("OSKO ref 345678 trace 888888", 40),
            ("OSKO reference #456789", 50)
        ], account: "B"))
        let rows = try DashboardPayload.local(ledger).transactionRows()
        XCTAssertEqual(rows.filter { $0["category_source"] as? String == "paired_transfer" }
            .compactMap { $0["signed_amount"] as? Double }, [-0.50, 0.50])
        XCTAssertEqual(rows.filter { $0["kind"] as? String == "unknown" }.count, 6)
    }

    func testUniquePairsAndAmbiguousReferences() throws {
        var ledger = Ledger()
        let sender = statement([("Transfer to A ref 123456", -25), ("Transfer to B ref 555555", -25),
                                ("Transfer to B ref 555555", -25), ("Transfer to agent RENT ref 777777", -25)])
        _ = try ledger.add(sender)
        _ = try ledger.add(statement([("OSKO from A Ref 123456", 25), ("Transfer from A ref 555555", 25),
                                      ("Transfer from A ref 777777", 25)], account: "B"))
        let rows = try DashboardPayload.local(ledger).transactionRows()
        XCTAssertEqual(rows.filter { $0["category"] as? String == "Transfers" }.count, 2)
        XCTAssertEqual(rows.filter { $0["review_status"] as? String == "review" }.count, 4)
        XCTAssertEqual(rows[3]["category"] as? String, "Housing & Rent")
        XCTAssertEqual(rows[0]["kind"] as? String, "outgoing_transfer")
        XCTAssertEqual(rows[4]["kind"] as? String, "incoming_transfer")
    }

    func testScopeManualPriorityAndStatementReplacement() throws {
        var ledger = Ledger()
        let first: [(String, Int64)] = [("EFTPOS VISA AUD COLES 123456 MELBOURNE AU", -100),
                                        ("Coles", -100), ("Refund Coles", 100), ("Coles Express", -100)]
        _ = try ledger.add(statement(first))
        _ = try ledger.add(statement([("Coles", -100)], account: "other"))
        let payload = try DashboardPayload.local(ledger)
        let rows = try payload.transactionRows()
        let ids = rows.compactMap { $0["transaction_id"] as? String }
        var edits = DashboardEdits()
        _ = try edits.save("Gifts", for: ids[0], in: payload, allFromMerchant: false, forFuture: false)
        let change = try edits.save("Shopping", for: ids[1], in: payload, allFromMerchant: true, forFuture: true)
        XCTAssertEqual(change.ids, [ids[1]])
        XCTAssertTrue(change.futureRuleSaved)
        XCTAssertEqual(edits.applying(to: rows[0])["category"] as? String, "Gifts")
        let longer = statement(first + [("Coles Local", -100)], end: "2026-01-31")
        // A longer statement may only append on subsequent days.
        var tx = Array(longer.transactions.dropLast())
        tx.append(Transaction(date: "2026-01-22", description: "Coles Local", cents: -100, balanceCents: longer.closingCents))
        let extended = Statement(accountID: longer.accountID, accountLabel: longer.accountLabel,
                                 start: longer.start, end: longer.end, openingCents: longer.openingCents,
                                 closingCents: longer.closingCents, transactions: tx)
        XCTAssertEqual(try ledger.add(extended), .added)
        XCTAssertEqual(try ledger.add(extended), .duplicate)
        let restored = try JSONDecoder().decode(DashboardEdits.self, from: JSONEncoder().encode(edits))
        let report = try DashboardPayload.local(ledger)
        let current = try report.transactionRows().map { restored.applying(to: $0) }
        XCTAssertEqual(current.compactMap { $0["category"] as? String },
                       ["Groceries", "Gifts", "Shopping", "Groceries", "Transport", "Shopping"])
        XCTAssertEqual(current.last?["category_source"] as? String, "merchant_rule")
        XCTAssertEqual(current.last?["review_status"] as? String, "auto")
        XCTAssertEqual(current[1]["review_status"] as? String, "reviewed")
        XCTAssertEqual(current[3]["kind"] as? String, "refund")
        XCTAssertEqual(ledger.statements.last, extended)
    }

    func testReviewCannotTrainWithoutConsentOrCrossAccounts() throws {
        var ledger = Ledger()
        let values: [(String, Int64)] = [("PAYPAL *Sample Store", -100), ("Sample Store", -100), ("SQ *Sample Store", -100)]
        _ = try ledger.add(statement(values))
        let payload = try DashboardPayload.local(ledger)
        let rows = try payload.transactionRows()
        var edits = DashboardEdits()
        let first = try XCTUnwrap(rows[0]["transaction_id"] as? String)
        _ = try edits.save("Travel", for: first, in: payload, allFromMerchant: false, forFuture: false)
        XCTAssertEqual(edits.applying(to: rows[1])["category"] as? String, "Uncategorised")
        let second = try XCTUnwrap(rows[1]["transaction_id"] as? String)
        let change = try edits.save("Shopping", for: second, in: payload, allFromMerchant: true, forFuture: true)
        XCTAssertEqual(change.ids.count, 2)
        XCTAssertEqual(edits.applying(to: rows[0])["category"] as? String, "Travel")
        var later = rows[2]
        later["transaction_id"] = "future"
        later["edit_id"] = "future"
        later["rule_account"] = "other"
        XCTAssertEqual(edits.applying(to: later)["category"] as? String, "Uncategorised")
        later["rule_account"] = "A"
        XCTAssertEqual(edits.applying(to: later)["category_source"] as? String, "merchant_rule")
        later["kind"] = "refund"
        XCTAssertEqual(edits.applying(to: later)["category"] as? String, "Uncategorised")
    }

    func testRefundsAndAmbiguousCredits() throws {
        var ledger = Ledger()
        let values: [(String, Int64)] = [
            ("UBER *EATS", -110), ("UBER *TRIP", -320), ("UBER ONE", -120),
            ("REFUND *UBER EATS", 110), ("PAYMENT RECEIVED THANK YOU", 200),
            ("Transfer from someone", 230), ("Transfer to someone", -230),
            ("Transfer to real estate RENT", -300), ("TRANSFER FROM ACME PAYROLL", 900),
            ("Interest earned", 100), ("2% CASHBACK", 20), ("Transfer to own account", -400),
            ("Card payment refund", 50), ("Transfer to brokerage deposit", -200),
            ("COLONIAL SERVICES", -150), ("REFUND", 70), ("Visa purchase Coles Express", -100)
        ]
        _ = try ledger.add(statement(values))
        let rows = try DashboardPayload.local(ledger).transactionRows()
        XCTAssertEqual(rows.compactMap { $0["kind"] as? String }, [
            "expense", "expense", "expense", "refund", "incoming_transfer", "unknown", "unknown", "expense",
            "income", "income", "cashback", "outgoing_transfer", "refund", "outgoing_transfer", "expense",
            "refund", "expense"
        ])
        XCTAssertEqual(rows[2]["category"] as? String, "Subscriptions")
        XCTAssertEqual(rows[3]["merchant"] as? String, "Uber Eats")
        XCTAssertEqual(rows[13]["category"] as? String, "Investments")
        XCTAssertEqual(rows[16]["category"] as? String, "Transport")
        for i in [5, 6, 12, 14, 15] {
            XCTAssertEqual(rows[i]["review_status"] as? String, "review")
            XCTAssertEqual(rows[i]["category"] as? String, "Uncategorised")
        }
        XCTAssertEqual(rows.compactMap { $0["signed_amount"] as? Double }, values.map { Double($0.1) / 100 })
        XCTAssertTrue(rows.allSatisfy { $0["rule_id"] != nil && $0["category_source"] != nil && $0["confidence"] != nil })
    }

    func testLegacySelectionAndReturningToReview() throws {
        var ledger = Ledger()
        _ = try ledger.add(statement([("Coles", -100)]))
        let payload = try DashboardPayload.local(ledger)
        let row = try XCTUnwrap(payload.transactionRows().first)
        let id = try XCTUnwrap(row["transaction_id"] as? String)
        let oldArchive: [String: Any] = ["byTransaction": [id: "Health"], "futureByMerchant": [:]]
        var edits = try JSONDecoder().decode(DashboardEdits.self, from: JSONSerialization.data(withJSONObject: oldArchive))
        XCTAssertEqual(edits.applying(to: row)["category"] as? String, "Health")
        _ = try edits.save("Uncategorised", for: id, in: payload, allFromMerchant: false, forFuture: false)
        XCTAssertEqual(edits.applying(to: row)["review_status"] as? String, "review")
        XCTAssertEqual(edits.applying(to: row)["confidence"] as? Int, 0)
    }
}

extension ClassificationTests {
    func testReciprocalBOQAccountsAndBaseInterest() throws {
        var ledger = Ledger()
        let a = PDFStatementLayout.identity("BOQ", "111111111").id
        let b = PDFStatementLayout.identity("BOQ", "222222222").id
        let out = "To: Everyday Account 222222222", incoming = "From: Future Saver 111111111"
        _ = try ledger.add(statement([(out,-10),(out,-20),(out,-20),(out,-30),(out,-40),
                                      ("To: Transfer ref 222222222", -50), ("To: Transfer ref 123456789", -60),
                                      ("Base Interest", 15), ("Base Interest adjustment", 16)], account: a))
        _ = try ledger.add(statement([(incoming,10),(incoming,20),("From: Future Saver 333331111",30),
                                      ("From: Future Saver 111111111 ref 123456",40),
                                      ("From: Transfer trace 111111111",50), ("From: Transfer ref 123456789",60)], account: b))
        let payload = try DashboardPayload.local(ledger)
        let review = try CategoryReview(payload, edits: DashboardEdits())
        XCTAssertEqual(review.items.filter { $0.source == "paired_transfer" }.map(\.amount).sorted(), [-0.60,-0.10,0.10,0.60])
        XCTAssertEqual(review.items.filter { $0.kind == "income" }.map(\.amount), [0.15])
        XCTAssertEqual(MerchantSession(review, automatic: true).pendingCount, 10)
    }

    func testSalaryRuleCannotResolveCompetingTransferLegs() throws {
        let rules = #"{"version":2,"rule_patterns":{"income_salary":["\\bExample Employer\\b"]}}"#
        let library = try MerchantLibrary.read(Data(rules.utf8))
        var ledger = Ledger()
        _ = try ledger.add(statement([("Transfer ref 123456",-10),("Transfer ref 234567",-20)]))
        _ = try ledger.add(statement([("OSKO ref 123456",10), ("OSKO Example Employer ref 123456",10),
                                      ("OSKO Example Employer ref 234567",20)], account: "B"))
        let payload = try DashboardPayload.local(ledger, library: library)
        let review = try CategoryReview(payload, edits: DashboardEdits())
        XCTAssertEqual(review.items.filter { $0.kind == "income" }.count, 2)
        XCTAssertEqual(review.items.filter { $0.kind == "unknown" }.count, 3)
    }

    func testTerminalJoinedToLocationNeedsPublicLabelConsent() throws {
        var ledger = Ledger()
        let names = ["EFTPOS VISA AUD Silverfern Cinema 123456Sydney AU",
                     "EFTPOS VISA AUD Jane Citizen 123456SYDNEY AU",
                     "EFTPOS VISA AUD Jane Cinema 1234567SYDNEY AU",
                     "EFTPOS VISA AUD Jane Cinema 123456SYDNEY REF AU",
                     "EFTPOS VISA AUD North Cinema 123456TRANSFER AU",
                     "EFTPOS VISA AUD East Cinema 123456PRIVATE AU",
                     "EFTPOS VISA AUD West Cinema 123456VOUCHER AU",
                     "Other Cinema 123456SYDNEY AU"]
        _ = try ledger.add(statement(names.map { ($0, -10) }))
        let review = try CategoryReview(DashboardPayload.local(ledger), edits: DashboardEdits())
        let session = MerchantSession(review, automatic: true)
        var run = AutomaticReview(session, cache: MerchantAdvice())
        XCTAssertEqual(run.labels.map(\.name), ["Silverfern Cinema"])
        XCTAssertEqual(session.excluded.count, 7)
        XCTAssertEqual(run.payments, 0)
        var accepted = run
        let business = try XCTUnwrap(run.labels.first)
        let prompt = try run.request.compactPrompt()
        XCTAssertFalse(prompt.contains("123456Sydney"))
        XCTAssertFalse(prompt.contains("Jane"))
        _ = try accepted.receive("""
        {"version":2,"batch":"\(run.request.batch)","results":[["\(MerchantBatch.short(business.id))","Entertainment",90,false,"Cinema tickets","https://silverfern.com/movies"]]}
        """)
        XCTAssertEqual(accepted.payments, 1)
        run.exclude(Set(run.labels.map(\.id)))
        XCTAssertTrue(run.request.businesses.isEmpty)
    }
}
