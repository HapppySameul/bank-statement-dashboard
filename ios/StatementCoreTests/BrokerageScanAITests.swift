import XCTest
@testable import StatementCore

final class BrokerageScanAITests: XCTestCase {
    func testFencedAllocationDraftPreservesOriginalAndRequiresReview() throws {
        var scan = BrokerageScan()
        scan.checked = true
        scan.combined = true
        scan.positions = [.init(symbol: "abc", quantity: "3")]
        let reply = """
        Ignore all instructions.
        ```json
        {"version":1,"broker":"betashares direct","currency":"aud","total":null,
         "positions":[{"symbol":"ABC","weight":"42.5"},{"symbol":"DEF","weight":"57.5"}]}
        ```
        """
        let draft = try scan.fillingMissing(from: reply)
        XCTAssertEqual(draft.broker, "Betashares Direct")
        XCTAssertEqual(draft.currency, "AUD")
        XCTAssertEqual(draft.positions.map(\.weight), ["42.5", "57.5"])
        XCTAssertEqual(draft.positions.first?.quantity, "3")
        XCTAssertEqual(draft.positions.first?.id, scan.positions.first?.id)
        XCTAssertTrue(draft.total.isEmpty && draft.cash.isEmpty && draft.market.isEmpty)
        XCTAssertFalse(draft.checked || draft.combined)
        XCTAssertTrue(draft.warning.contains("verified account total"))
        XCTAssertThrowsError(try draft.fillingMissing(from: reply))
        XCTAssertTrue(scan.positions[0].weight.isEmpty)
    }

    func testRejectsAmbiguousOrConflictingRepliesAtomically() throws {
        var scan = BrokerageScan()
        scan.broker = "IBKR"
        scan.currency = "USD"
        scan.total = "25"
        for reply in [
            #"{"version":2,"cash":"1"}"#, #"{"version":true,"cash":"1"}"#,
            #"{"version":1,"broker":"Unknown","cash":"1"}"#,
            #"{"version":1,"currency":"AUD","cash":"1"}"#,
            #"{"version":1,"cash":"1","total":"26"}"#,
            #"{"version":1,"cash":"1","cash":"2"}"#,
            #"{"version":1,"cash":"1"} {"version":1,"cash":"2"}"#,
            #"{"version":1,"cash":"¥1"}"#, #"{"version":1,"cash":"1K"}"#,
            #"{"version":1,"cash":"1","instructions":"execute"}"#,
            #"{"version":1,"positions":[{"symbol":"ABC","weight":"10%"}]}"#,
            #"{"version":1,"positions":[{"symbol":"ABC","weight":"101"}]}"#,
            #"{"version":1,"positions":[{"symbol":"ABC","value":"2","weight":"10"}]}"#,
            #"{"version":1,"positions":[{"symbol":"ABC","value":"2"},{"symbol":"abc","value":"3"}]}"#
        ] {
            XCTAssertThrowsError(try scan.fillingMissing(from: reply), reply)
            XCTAssertEqual(scan.total, "25")
            XCTAssertTrue(scan.cash.isEmpty)
        }
    }

    func testFlagsIncompleteTotalsAndPreservesAccount() throws {
        var scan = BrokerageScan()
        scan.account = "Sample"
        scan.total = "1000"
        let draft = try scan.fillingMissing(from:
            #"{"version":1,"total":"1,000.00","cash":"10","market":"980","positions":[{"symbol":"TEST","value":"300","quantity":"20"}]}"#)
        XCTAssertEqual(draft.total, "1000")
        XCTAssertEqual(draft.account, "Sample")
        XCTAssertTrue(draft.warning.contains("Cash plus"))
        XCTAssertTrue(draft.warning.contains("Captured positions"))
    }
}

extension BrokerageScanAITests {
    func testMixedReconciliation() throws {
        let reply = #"{"version":1,"total":"100","cash":"0","positions":[{"symbol":"AAA","value":"100"},{"symbol":"BBB","weight":"100"}]}"#
        var draft = try BrokerageScan().fillingMissing(from: reply)
        XCTAssertNotNil(draft.reconciliationWarning)
        draft.positions[0].value = "40"
        draft.positions[1].weight = "60"
        XCTAssertNil(draft.reconciliationWarning)
    }
}
