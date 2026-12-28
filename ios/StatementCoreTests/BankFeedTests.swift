import XCTest
@testable import StatementCore

final class BankFeedTests: XCTestCase {
    let csv = """
    account,bank,lastFour,currency,from,to,closingMinor,id,date,description,status,amountMinor
    1,BOQ,1234,AUD,2025-02-01,2025-02-02,950,a,2025-02-01,Purchase,POSTED,-100
    1,BOQ,1234,AUD,2025-02-01,2025-02-02,950,b,2025-02-02,Transfer,POSTED,-200
    1,BOQ,1234,AUD,2025-02-01,2025-02-02,950,c,2025-02-02,Refund,POSTED,150
    1,BOQ,1234,AUD,2025-02-01,2025-02-02,950,d,2025-02-02,Hold,PENDING,-500
    """
    func fixture() throws -> Ledger {
        var ledger = Ledger()
        _ = try ledger.add(Statement(accountID: "pdf", accountLabel: "BOQ ••1234", start: "2025-02-01",
            end: "2025-02-01", openingCents: 1100, closingCents: 1000,
            transactions: [Transaction(date: "2025-02-01", description: "Purchase", cents: -100, balanceCents: 1000)]))
        return ledger
    }

    func testOverlapRepeatAndSameDay() throws {
        var ledger = try fixture()
        let account = try BankFeed.csv(csv).accounts[0]
        XCTAssertEqual(try ledger.accept(account, matching: "pdf", source: "test"), 2)
        ledger = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(try ledger.accept(account, matching: "pdf", source: "test"), 0)
        let before = ledger.statements.flatMap(\.transactions)
        XCTAssertEqual(before.map(\.cents), [-100,-200,150])
        let updated = csv.replacingOccurrences(of: "PENDING", with: "POSTED").replacingOccurrences(of: "950", with: "450")
        XCTAssertEqual(try ledger.accept(BankFeed.csv(updated).accounts[0], matching: "pdf", source: "test"), 1)
        XCTAssertTrue(ledger.statements.flatMap(\.transactions).starts(with: before))
        XCTAssertEqual(ledger.statements.last?.closingCents, 450)
        XCTAssertThrowsError(try ledger.accept(account, matching: "pdf", source: "test"))
    }

    func testRollingFeedAndLateCorrection() throws {
        var ledger = try fixture()
        let rolling = csv.replacingOccurrences(of: "AUD,2025-02-01", with: "AUD,2025-01-01")
            + "\n1,BOQ,1234,AUD,2025-01-01,2025-02-02,950,z,2025-01-02,Old,POSTED,100"
        let account = try BankFeed.csv(rolling).accounts[0]
        XCTAssertEqual(try ledger.accept(account, matching: "pdf", source: "test"), 2)
        XCTAssertEqual(ledger.feedLinks?["test:1"]?.from, "2025-02-01")
        XCTAssertEqual(ledger.feedLinks?["test:1"]?.posted.count, 3)
        let before = ledger.statements
        var correction = account
        correction.transactions.append(.init(id: "late", date: "2025-02-01", description: "Late", status: "POSTED", amountMinor: 100))
        XCTAssertThrowsError(try ledger.accept(correction, matching: "pdf", source: "test"))
        XCTAssertEqual(ledger.statements, before)
    }

    func testPDFThenFeedFromActualImporter() throws {
        var ledger = Ledger()
        let pdf = try StatementImporter.read(ExampleStatement.pdf())
        _ = try ledger.add(pdf)
        let next = try XCTUnwrap(StatementDate.nextDay(pdf.end))
        let rows = pdf.transactions.enumerated().map { index, row in
            BankFeed.Row(id: String(index), date: row.date, description: row.description, status: "POSTED", amountMinor: row.cents)
        }
        let feed = BankFeed.Account(id: "example", bank: "BOQ", name: "Demo", currency: "AUD", from: pdf.start,
            to: next, closingMinor: pdf.closingCents + 1, transactions: rows + [
                .init(id: "interest", date: next, description: "Interest", status: "POSTED", amountMinor: 1)], lastFour: "1234")
        XCTAssertEqual(try ledger.accept(feed, matching: pdf.accountID, source: "test"), 1)
        XCTAssertEqual(try ledger.add(pdf), .duplicate)
        XCTAssertEqual(ledger.statements.first, pdf)
        XCTAssertEqual(try ledger.accept(feed, matching: pdf.accountID, source: "test"), 0)
    }

    func testHold() throws {
        var ledger = try fixture()
        for (a,b) in [("Purchase","Unknown"),("AUD","USD"),("950","900"),("02-02","02-31"),
                      ("POSTED","UNKNOWN"),(",b,",",c,"),("02-01","01-31")] {
            let input = try BankFeed.csv(csv.replacingOccurrences(of: a, with: b))
            XCTAssertThrowsError(try ledger.accept(input.accounts[0], matching: "pdf", source: "test"), a)
            XCTAssertNil(ledger.feedLinks)
            XCTAssertEqual(ledger.statements.count, 1)
        }
    }
}

extension BankFeedTests {
    func testEqualBalanceWrongAccount() throws {
        var ledger = Ledger()
        for digits in ["1111", "2222"] {
            _ = try ledger.add(Statement(accountID: digits, accountLabel: "BOQ ••" + digits,
                start: "2025-01-01", end: "2025-01-31", openingCents: 1000, closingCents: 1000, transactions: []))
        }
        let raw = #"{"id":"demo","bank":"BOQ","name":"Savings","lastFour":"1111","currency":"AUD","from":"2025-02-01","to":"2025-02-01","closingMinor":749,"transactions":[{"id":"a","date":"2025-02-01","description":"Coffee","amountMinor":-251,"status":"POSTED"}]}"#
        let account = try JSONDecoder().decode(BankFeed.Account.self, from: Data(raw.utf8))
        var other = account
        other.lastFour = nil
        XCTAssertThrowsError(try ledger.accept(other, matching: "1111", source: "Openfeed"))
        let collision = try JSONDecoder().decode(BankFeed.Account.self, from: Data(raw.replacingOccurrences(of: "demo", with: "demo2").utf8))
        XCTAssertFalse(BankFeed(accounts: [account, collision]).unique(account))
        var ambiguous = ledger
        _ = try ambiguous.add(Statement(accountID: "third", accountLabel: "BOQ ••1111", start: "2025-01-01", end: "2025-01-31", openingCents: 1000, closingCents: 1000, transactions: []))
        XCTAssertThrowsError(try ambiguous.accept(account, matching: "1111", source: "Openfeed"))
        XCTAssertNil(ambiguous.feedLinks)
        let before = ledger.statements
        let empty = BankFeed.Account(id: "demo", bank: "BOQ", name: "Test", currency: "AUD", from: "2025-01-31", to: "2025-01-31", closingMinor: 1000, transactions: [], lastFour: "2222")
        XCTAssertEqual(try ledger.accept(empty, matching: "2222", source: "Openfeed"), 0)
        try ledger.releaseUnusedLink("Openfeed:demo")
        XCTAssertThrowsError(try ledger.accept(account, matching: "2222", source: "Openfeed"))
        XCTAssertNil(ledger.feedLinks)
        XCTAssertTrue(ledger.statements == before)
        XCTAssertEqual(try ledger.accept(account, matching: "1111", source: "Openfeed"), 1)
        XCTAssertEqual(try ledger.accept(account, matching: "1111", source: "Openfeed"), 0)
        XCTAssertThrowsError(try ledger.releaseUnusedLink("Openfeed:demo"))
        XCTAssertEqual(ledger.statements.last?.closingCents, 749)
    }
}
