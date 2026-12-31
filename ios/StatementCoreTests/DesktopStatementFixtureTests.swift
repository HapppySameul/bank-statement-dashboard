import XCTest
@testable import StatementCore

final class DesktopStatementFixtureTests: XCTestCase {
    func testEveryRetailIssuerReconcilesWithTheDesktopFixtures() throws {
        let directory = try fixtures()
        for (name, _) in RetailBankProfiles.profiles {
            let statement = try StatementImporter.read(pdf(name, in: directory))
            XCTAssertTrue(statement.accountLabel.hasPrefix(name + " ••"), name)
            XCTAssertEqual(statement.transactions.map(\.cents), [-1_000, 2_000], name)
            XCTAssertEqual(statement.closingCents, 11_000, name)
        }
    }

    func testLayoutVariantsAndInvalidFiles() throws {
        let directory = try fixtures()
        let expected: [(name: String, amounts: [Int64])] = [
            ("reverse", [-1_000, 2_000]), ("printed-only", [-1_000, 2_000]),
            ("up-grouped", [-1_000, 2_000]), ("ING", [150_000, -4_520, -50_000, 200_000]),
            ("anz-multi", [-4_000, 20_000, -2_000, 5_000]), ("cba-signed", [-2_500, 1_000, 50])
        ]
        for (name, cents) in expected {
            let statement = try StatementImporter.read(pdf(name, in: directory))
            XCTAssertEqual(statement.transactions.map(\.cents), cents, name)
        }
        let inactive = try StatementImporter.read(pdf("zero", in: directory))
        XCTAssertEqual(inactive.closingCents, -2_000)
        XCTAssertTrue(inactive.transactions.isEmpty)
        var consecutive = Ledger()
        _ = try consecutive.add(StatementImporter.read(pdf("cba-signed", in: directory)))
        _ = try consecutive.add(StatementImporter.read(pdf("cba-next", in: directory)))
        XCTAssertEqual(consecutive.review(month: "2026-01").transactions.count, 3)
        for name in ["anz-bad", "anz-incomplete", "bad-total", "missing", "cba-bad", "beta-bad", "ibkr-bad"] {
            XCTAssertThrowsError(try StatementImporter.readDocument(pdf(name, in: directory)), name)
        }
    }

    func testMultipleHSBCPeriodsAndAccountsCommitAtomically() throws {
        let directory = try fixtures()
        let document = try StatementImporter.readDocument(pdf("HSBC", in: directory))
        guard case .bank(let periods) = document else { return XCTFail("Expected bank periods") }
        XCTAssertEqual(periods.map(\.closingCents), [86_649, 261_019])
        XCTAssertEqual(periods.map { $0.transactions.count }, [7, 3])
        var ledger = Ledger()
        XCTAssertEqual(try ledger.add(document), 2)
        XCTAssertEqual(try ledger.add(document), 0)

        let multi = try StatementImporter.readDocument(pdf("hsbc-multi", in: directory))
        guard case .bank(let accounts) = multi else { return XCTFail("Expected bank accounts") }
        XCTAssertEqual(Set(accounts.map(\.accountID)).count, 2)
        var conflict = Ledger()
        let original = accounts[1]
        XCTAssertEqual(try conflict.add(.init(accountID: original.accountID, accountLabel: original.accountLabel,
                                              start: original.start, end: original.end, openingCents: 0,
                                              closingCents: 0, transactions: [])), .added)
        XCTAssertThrowsError(try conflict.add(multi))
        XCTAssertEqual(conflict.statements.count, 1)
    }

    func testBrokerStatementsUpdateDashboardAfterReload() throws {
        let directory = try fixtures()
        let aud = try StatementImporter.readDocument(pdf("Betashares", in: directory))
        let usd = try StatementImporter.readDocument(pdf("IBKR", in: directory))
        guard case .brokerage(let ibkr) = usd else { return XCTFail("Expected brokerage statement") }
        XCTAssertEqual(ibkr.holdings.first?.marketValueCents, 8_500)
        var ledger = Ledger()
        XCTAssertEqual(try ledger.add(aud), 1)
        XCTAssertEqual(try ledger.add(usd), 1)
        XCTAssertEqual(try ledger.add(usd), 0)
        XCTAssertEqual(try ledger.add(StatementImporter.read(pdf("ANZ", in: directory))), .added)
        let reloaded = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
        let netWorth = try XCTUnwrap(JSONSerialization.jsonObject(with: DashboardPayload.local(reloaded).netWorth) as? [String: Any])
        let latest = try XCTUnwrap((netWorth["months"] as? [[String: Any]])?.last)
        let months = try XCTUnwrap(netWorth["months"] as? [[String: Any]])
        XCTAssertTrue(months.contains { $0["cash"] as? Double == 110 })
        XCTAssertTrue(months.contains { $0["investments"] as? Double == 100 })
        XCTAssertEqual(latest["date"] as? String, ibkr.end)
        XCTAssertEqual(latest["complete"] as? Bool, false)
        XCTAssertEqual(latest["cash"] as? Double, 0)
        let positions = try XCTUnwrap(netWorth["holdings"] as? [[String: Any]])
        XCTAssertTrue(positions.contains { $0["currency"] as? String == "USD" && $0["statementValue"] as? Double == 85 })
        XCTAssertTrue(positions.contains { $0["symbol"] as? String == "EXM" && $0["units"] as? Double == 3.5 })

        var withRates = reloaded
        withRates.setUSDRates([ibkr.end: Decimal(string: "1.50")!, "2026-01-01": 42])
        let restoredRates = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(withRates))
        XCTAssertEqual(restoredRates.usdToAUDByDate?.count, 1)
        let provider = DisplayRates(amount: 1, base: "EUR", date: ibkr.end, rates: ["USD": 1, "AUD": 1.5])
        let converted = StatementValuations.report(restoredRates, displayRates: provider)
        let convertedLatest = try XCTUnwrap((converted["months"] as? [[String: Any]])?.last)
        XCTAssertEqual(convertedLatest["complete"] as? Bool, false)
        XCTAssertEqual(convertedLatest["investments"] as? Double, 157.50)
    }

    func testEncryptedFileUsesTheSuppliedPassword() throws {
        let data = try pdf("encrypted", in: fixtures())
        XCTAssertThrowsError(try StatementImporter.readDocument(data))
        XCTAssertThrowsError(try StatementImporter.inspect(data, passwords: ["incorrect"], correctingPassword: true)) {
            guard case ImportError.wrongPassword = $0 else { return XCTFail("Wrong password needs its own diagnosis") }
        }
        let automatic = try StatementImporter.inspect(data, passwords: [], savedPasswords: {
            ["previously-used-placeholder", "fictional-user-password"]
        })
        XCTAssertEqual(automatic.passwordUsed, 1)
        guard case .bank(let statements) = try StatementImporter.readDocument(data, password: "fictional-user-password") else {
            return XCTFail("Expected bank statement after opening the encrypted fixture")
        }
        XCTAssertEqual(statements.first?.closingCents, 11_000)
    }

    private func fixtures() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["STATEMENT_TEST_FIXTURES"] else {
                                 throw XCTSkip("Set STATEMENT_TEST_FIXTURES to run the desktop PDF fixtures.")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private func pdf(_ name: String, in directory: URL) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(name).appendingPathExtension("pdf"))
    }
}
