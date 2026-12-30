import XCTest
@testable import StatementCore

final class BrokerageCSVTests: XCTestCase {
    private let line = BrokerageCSV.example
    private func read(_ body: String) throws -> BrokerageStatement {
        try BrokerageCSV.read(Data((BrokerageCSV.header + "\r\n" + body + "\r\n").utf8))
    }

    func testSourceDuplicatesAndDistinctListings() throws {
        let statement = try read(line)
        XCTAssertEqual(statement.holdings.first?.price, 40.25)
        XCTAssertEqual(statement.cashCents, 1000)
        var ledger = Ledger()
        XCTAssertEqual(try ledger.importVerified(.brokerage(statement), fingerprint: "1"), 1)
        XCTAssertEqual(try ledger.importVerified(.brokerage(statement), fingerprint: "2"), 0)
        let conflict = try read(line.replacingOccurrences(of: "10.00,90.50", with: "20.00,100.50"))
        XCTAssertThrowsError(try ledger.importVerified(.brokerage(conflict), fingerprint: "3"))
        XCTAssertFalse(ledger.hasImported("3"))
        let two = (line + "\n" + line.replacingOccurrences(of: "NYSE ARCA", with: "NASDAQ")).replacingOccurrences(of: "90.50", with: "171.00")
        XCTAssertEqual(try read(two).holdings.count, 2)
        XCTAssertThrowsError(try read(two.replacingOccurrences(of: "NASDAQ", with: "ARCX")))
        let beta = try read("Betashares,123456,2025-03-31,AUD,ASX,QLTY,0.5,41,20.50,10,30.50")
        XCTAssertEqual(try ledger.importVerified(.brokerage(beta), fingerprint: "4"), 1)
        XCTAssertEqual(ledger.brokerageStatements.count, 2)
    }

    func testMalformedOrAmbiguousInputs() {
        XCTAssertThrowsError(try StatementImporter.readDocument(Data("%PDF-1.4\nIBKR\n%%EOF".utf8)))
        for body in [line + ",", line + "\n" + line, line + "\n" + line.replacingOccurrences(of: "U1234567", with: "U1234568"),
                     line.replacingOccurrences(of: "2025-03-31", with: "2025-02-30"),
                     line.replacingOccurrences(of: "USD", with: "EUR"),
                     line.replacingOccurrences(of: "40.25", with: "40.26"),
                     line.replacingOccurrences(of: "90.50", with: "90.51"),
                     line.replacingOccurrences(of: "NYSE ARCA", with: "")] {
            XCTAssertThrowsError(try read(body))
        }
    }

    func testOverlapAcrossStatementFormats() throws {
        let csv = try read(line)
        let pdf = BrokerageStatement(accountID: csv.accountID, accountLabel: csv.accountLabel,
                                     start: "2025-03-01", end: "2025-04-01", currency: "USD",
                                     openingCents: 0, closingCents: 9050, cashCents: 1000,
                                     holdings: csv.holdings, checks: ["NAV"])
        var ledger = Ledger()
        XCTAssertEqual(try ledger.importVerified(.brokerage(pdf), fingerprint: "PDF"), 1)
        XCTAssertThrowsError(try ledger.importVerified(.brokerage(csv), fingerprint: "CSV"))
        XCTAssertEqual(ledger.brokerageStatements, [pdf])
    }

    func testDisplayRateEstimatesDoNotMutateLedger() throws {
        var ledger = Ledger()
        _ = try ledger.add(.brokerage(read(line)))
        let rates = DisplayRates(amount: 1, base: "EUR", date: "2025-03-31", rates: ["USD": 1, "AUD": 1.5])
        let converted = StatementValuations.report(ledger, displayRates: rates)
        XCTAssertEqual((converted["months"] as? [[String: Any]])?.first?["investments"] as? Double, 135.75)
        XCTAssertTrue((converted["fxNote"] as? String)?.contains("Frankfurter") == true)
        XCTAssertNil(ledger.usdToAUDByDate)
        let missing = StatementValuations.report(ledger)
        XCTAssertEqual((missing["months"] as? [[String: Any]])?.first?["complete"] as? Bool, false)
        XCTAssertNil((missing["holdings"] as? [[String: Any]])?.first?["audValue"])
    }
}
