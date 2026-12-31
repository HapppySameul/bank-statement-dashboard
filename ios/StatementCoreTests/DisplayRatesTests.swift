import XCTest
@testable import StatementCore

final class DisplayRatesTests: XCTestCase {
    func testCrossRatesAndInvalidSnapshots() throws {
        let now = Date(timeIntervalSince1970: 86400 * 6)
        var quotes = Dictionary(uniqueKeysWithValues: DisplayRates.codes.map { ($0, Decimal(1)) })
        quotes["AUD"] = 1.6
        quotes["USD"] = 1.2
        func read(_ date: String = "1970-01-01") throws -> DisplayRates? {
            let table = DisplayRates(amount: 1, base: "EUR", date: date, rates: quotes)
            return DisplayRates.read(try JSONEncoder().encode(table), now: now)
        }
        let table = try XCTUnwrap(read())
        XCTAssertEqual(table.age(now), 6)
        XCTAssertEqual(DisplayRates.codes.count, 16)
        let (usd, aud) = try XCTUnwrap(table.ratio("USD"))
        XCTAssertEqual(Decimal(100) * Decimal(usd) / Decimal(aud), 75)
        let (eur, _) = try XCTUnwrap(table.ratio("EUR"))
        XCTAssertEqual(Decimal(100) * Decimal(eur) / Decimal(aud), 62.5)
        let fallback = DisplayMoney(code: "USD", table: nil).text(100)
        XCTAssertTrue(fallback.contains("AUD"))
        XCTAssertFalse(fallback.contains("USD"))
        let converted = DisplayMoney(code: "USD", table: table).text(100)
        XCTAssertTrue(converted.contains("USD") && converted.contains("75") && converted.contains("AUD"))
        for code in ["KRW", "JPY"] {
            let text = DisplayMoney(code: code, table: table).text(4)
            XCTAssertTrue(text.components(separatedBy: " · ")[0].hasSuffix("3"))
        }
        XCTAssertNil(try read("1970-01-08"))
        XCTAssertNil(try read("1970-02-30"))
        quotes["AUD"] = 0
        XCTAssertNil(try read())
        quotes["AUD"] = 1
        quotes["JPY"] = nil
        XCTAssertNil(try read())
    }

    func testPreviousMissingRateStaysVisibleAndOriginalSurvives() throws {
        var ledger = Ledger()
        for end in ["2025-01-31", "2025-02-28"] {
            let statement = BrokerageStatement(accountID: "test", accountLabel: "Test",
                start: String(end.prefix(8)) + "01", end: end, currency: "USD",
                openingCents: 10000, closingCents: 10000, cashCents: 10000, holdings: [], checks: [])
            XCTAssertEqual(try ledger.add(.brokerage(statement)), 1)
            XCTAssertEqual(try ledger.add(.brokerage(statement)), 0)
        }
        ledger.setUSDRates(["2025-02-28": 0.70])
        let report = StatementValuations.report(ledger)
        let problems = try XCTUnwrap(report["problems"] as? [String])
        XCTAssertTrue(problems.joined().contains("2025-01-31"))
        XCTAssertTrue(problems.joined().contains("2025-02-28"))
        let holding = try XCTUnwrap((report["holdings"] as? [[String: Any]])?.first)
        XCTAssertEqual(holding["statementValue"] as? Double, 100)
        XCTAssertEqual(holding["currency"] as? String, "USD")
        XCTAssertNil(holding["audValue"])
        let provider = DisplayRates(amount: 1, base: "EUR", date: "2025-02-28", rates: ["USD": 2, "AUD": 3])
        let priced = StatementValuations.report(ledger, displayRates: provider)
        for key in ["investmentStatements", "holdings"] {
            let row = try XCTUnwrap((priced[key] as? [[String: Any]])?.first)
            XCTAssertEqual(row["audValue"] as? Double, 150)
        }
        let note = try XCTUnwrap(priced["fxNote"] as? String)
        XCTAssertTrue(note.contains("Frankfurter · 2025-02-28 · stale"))
        XCTAssertTrue(note.contains("unverified saved FX excluded"))
        XCTAssertEqual(ledger.usdToAUDByDate?["2025-02-28"], 0.70)
    }

    func testRunningBalanceUsesOriginalPeriodAndSignedCents() throws {
        var ledger = Ledger()
        let transaction = Transaction(date: "2026-03-22", description: "Test",
                                      cents: -49313, balanceCents: 150687)
        let statement = Statement(accountID: "Test", accountLabel: "Test", start: "2026-03-01",
                                  end: "2026-03-31", openingCents: 200000, closingCents: 150687,
                                  transactions: [transaction])
        XCTAssertEqual(try ledger.add(statement), .added)
        let row = try XCTUnwrap(DashboardPayload.local(ledger).transactionRows().first)
        XCTAssertEqual(row["statement_start"] as? String, statement.start)
        XCTAssertEqual(row["statement_end"] as? String, statement.end)
        XCTAssertEqual(row["signed_amount"] as? Double, -493.13)
        XCTAssertEqual(ledger.statements.first?.closingCents, 150687)
    }
}
