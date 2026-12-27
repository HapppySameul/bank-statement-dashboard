import XCTest
@testable import StatementCore

final class DashboardPayloadTests: XCTestCase {
    func testDesktopImportRetainsReportDataWithoutUsingFileScripts() throws {
        let exported = """
        <html><script>throw new Error("untrusted script")</script>
            const transactions = [{"transaction_id":"a1","date":"2026-03-05","merchant":"A </script> Cafe","category":"Groceries","kind":"expense","debit":85,"credit":0}];
            const statements = [{"account":"BOQ","statement_start":"2026-03-01","statement_end":"2026-03-31","reconciled":true}];
            const categoryOptions = ["Groceries","Cafes & Drinks"];
            const netWorth = {"available":true,"asOf":"2026-03-31","months":[{"date":"2026-03-31","netWorth":1610}],"years":{},"holdings":[],"fx":{"CNY":{"audRate":4.95}}};
        </html>
        """
        let payload = try DashboardPayload.readDesktopExport(Data(exported.utf8))
        XCTAssertEqual(try payload.transactionRows().first?["debit"] as? Int, 85)
        XCTAssertEqual(try payload.categoryNames(), ["Groceries", "Cafes & Drinks"])
        let html = try payload.html(template: "<head></head><script>const rows=__TRANSACTIONS_JSON__;const worth=__NET_WORTH_JSON__;</script>",
                                    plotly: "", edits: DashboardEdits(), nonce: "test", subtitle: "Export")
        XCTAssertTrue(html.contains("1610"))
        XCTAssertTrue(html.contains("Cafe"))
        XCTAssertFalse(html.contains("</script> Cafe"))
        XCTAssertFalse(html.contains("untrusted script"))
        XCTAssertTrue(html.contains("script-src 'nonce-test'"))
    }

    func testCategoryEditAppliesToOtherImportsFromMerchant() throws {
        var ledger = Ledger()
        _ = try ledger.add(StatementImporter.read(ExampleStatement.pdf()))
        let payload = try DashboardPayload.local(ledger)
        let row = try XCTUnwrap(payload.transactionRows().first { $0["merchant"] as? String == "Neighbourhood Grocer" })
        let id = try XCTUnwrap(row["transaction_id"] as? String)
        var edits = DashboardEdits()
        let change = try edits.save("Shopping", for: id, in: payload, allFromMerchant: true, forFuture: true)
        XCTAssertEqual(change.ids, [id])
        XCTAssertTrue(change.futureRuleSaved)
        let restored = try JSONDecoder().decode(DashboardEdits.self, from: JSONEncoder().encode(edits))
        XCTAssertEqual(restored.applying(to: row)["category_source"] as? String, "dashboard_manual")
        var later = row
        later["transaction_id"] = "future-statement"
        XCTAssertEqual(restored.applying(to: later)["category"] as? String, "Shopping")
    }
}
