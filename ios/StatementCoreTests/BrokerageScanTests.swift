import XCTest
@testable import StatementCore
#if os(macOS)
import AppKit
#endif

final class BrokerageScanTests: XCTestCase {
    let layouts = [
        [["IBKR"],["Net Liquidation","1234.56"],["Cash","34.56"],["Ticker","Qty","Mkt Value","P&L"],["MSFT","12","1200.00","91.23"]],
        [["Betashares Direct"],["Portfolio Value","1234.56"],["Cash","34.56"],["Ticker","Value"],["BGBL","1200.00"]],
        [["国泰海通"],["总资产","1234.56"],["可用","34.56"],["总市值","1200.00"],["证券代码","市值","回本涨幅"],["600519","1200.00","99.99%"]]
    ]
    func parse(_ rows: [[String]]) -> BrokerageScan {
        BrokerageScan.parse(rows.enumerated().flatMap { i,row in
            row.enumerated().map { j,text in
                BrokerageScan.Cell(text: text, box: CGRect(x: 0.02+Double(j)*0.23, y: 0.9-Double(i)*0.09, width: 0.16, height: 0.04))
            }
        })
    }
    func testGeometry() throws {
        for (i,rows) in layouts.enumerated() {
            let scan = parse(rows)
            XCTAssertEqual(scan.suggestion, BrokerageScan.brokers[i])
            XCTAssertEqual(scan.total, "1234.56")
            XCTAssertEqual(i == 2 ? scan.available : scan.cash, "34.56")
            XCTAssertEqual(scan.positions.first?.value, "1200.00")
            XCTAssertEqual(scan.positions.first?.quantity, i == 0 ? "12" : "")
            XCTAssertTrue(scan.broker == scan.suggestion && scan.currency.isEmpty)
        }
        XCTAssertTrue(parse([["同花顺"],["可用","1"]]).suggestion.isEmpty)
        XCTAssertTrue(parse([["可用","1"]]).cash.isEmpty)
        XCTAssertTrue(parse([["Cash","1"],["Cash","2"]]).cash.isEmpty)
        XCTAssertTrue(parse([["Account value","1.2K"],["P&L","99"]]).total.isEmpty)
        XCTAssertTrue(parse([["Ticker","Value","P&L"],["TEST","99"]]).positions.isEmpty)
        for raw in ["1,2", "7.881", "1e2", "1O", "0%", ""] { XCTAssertNil(BrokerageScan.amount(raw)) }
    }
    func testGenericPaste() throws {
        XCTAssertTrue(BrokerageScan.pasted("Ticker|Value|Qty\nABC||12").positions.isEmpty)
        XCTAssertTrue(BrokerageScan.pasted("Cash|20\n" + String(repeating: "x", count: 30001)).cash.isEmpty)
        var scan = BrokerageScan.pasted("Total Value|500.00\nTicker|Weight\nABC|12.5%")
        scan.broker = "Other"
        scan.weightBasis = "account"
        scan.other = "Example"
        scan.account = "Test"
        scan.currency = "AUD"
        scan.checked = true
        let json = try BrokerageScan.snapshot([scan], date: "2025-01-10", rates: [:], fxDate: "", source: "")
        XCTAssertTrue(json.contains(#""market_value":62.5"#))
        XCTAssertTrue(json.contains(#""reported_weight_percent":12.5"#))
        XCTAssertFalse(json.contains("quantity"))
    }

    func testConfirmation() throws {
        var scans = layouts.map(parse)
        func snapshot() throws -> String {
            try BrokerageScan.snapshot(scans, date: "2025-01-10", rates: ["USD":"1.51","CNY":"0.22"],
                                       fxDate: "2025-01-09", source: "Fixture")
        }
        XCTAssertThrowsError(try snapshot())
        for i in scans.indices {
            scans[i].broker = BrokerageScan.brokers[i]
            scans[i].currency = ["USD","AUD","CNY"][i]
            scans[i].account = "Example"
            scans[i].checked = true
        }
        XCTAssertThrowsError(try snapshot())
        scans[0].combined = true
        let doc = try JSONSerialization.jsonObject(with: Data(snapshot().utf8)) as? [String:Any]
        let accounts = try XCTUnwrap(doc?["accounts"] as? [[String:Any]])
        XCTAssertEqual(accounts.count, 3)
        XCTAssertEqual(accounts[2]["reported_market_value"] as? Double, 1200)
        XCTAssertNil((accounts[1]["holdings"] as? [[String:Any]])?.first?["quantity"])
        scans.append(scans[0])
        XCTAssertThrowsError(try snapshot())
        scans.removeLast()
        scans[1].positions.append(scans[1].positions[0])
        XCTAssertThrowsError(try snapshot())
    }
    #if os(macOS)
    func testVisionScreenshots() throws {
        for (i,rows) in layouts.enumerated() {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2000, pixelsHigh: 1650,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSColor.white.setFill()
            NSRect(x: 0,y: 0,width: 2000,height: 1650).fill()
            for (r,row) in rows.enumerated() {
                for (c,word) in row.enumerated() {
                    // Align each table column by its centre even when the
                    // system font or the Chinese fallback font changes.
                    let font = NSFont.systemFont(ofSize: 56, weight: .medium)
                    let style: [NSAttributedString.Key:Any] = [.font:font,.foregroundColor:NSColor.black]
                    let width = (word as NSString).size(withAttributes: style).width
                    let x = row.count < 3 ? CGFloat(80 + c * 1050) : CGFloat(250 + c * 500) - width / 2
                    (word as NSString).draw(at: NSPoint(x: x,y: CGFloat(1450-r*170)), withAttributes: style)
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            if let path = ProcessInfo.processInfo.environment["LEDGER_SYNTHETIC_IMAGES"] {
                try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("sample\(i).png"))
            }
            let scan = try BrokerageScan.recognize(data)
            if scan.positions.isEmpty { XCTFail("Synthetic layout \(i) produced no positions. OCR: \(scan.observed)") }
            XCTAssertEqual(scan.total, "1234.56", "layout \(i)")
            XCTAssertEqual(i == 2 ? scan.available : scan.cash, "34.56", "layout \(i)")
            XCTAssertEqual(scan.positions.first?.value, "1200.00", "layout \(i)")
            XCTAssertEqual(scan.positions.first?.quantity, i == 0 ? "12" : "", "layout \(i)")
        }
    }
    #endif
}

extension BrokerageScanTests {
    func testMobileCardsAndCroppedValues() throws {
        let scan = parse([["A$150.00"],["+1%","+A$8.00"],["HOLDINGS"],["AAA","A$50.00"],
                          ["Betashares example","-0.30%"],["BBB","A$100.00"],["CCC","A$1O0"]])
        XCTAssertEqual(scan.broker, "Betashares Direct")
        XCTAssertEqual(scan.currency, "AUD")
        XCTAssertEqual(scan.total, "150.00")
        XCTAssertEqual(scan.positions.map(\.value), ["50.00","100.00"])
        XCTAssertTrue(scan.positions.allSatisfy { $0.quantity.isEmpty && $0.weight.isEmpty })
        XCTAssertTrue(parse([["IBKR"],["Betashares"],["Total Value","20"]]).total.isEmpty)
        XCTAssertTrue(parse([["HOLDINGS"],["AAA","A$50.00"]]).broker.isEmpty)
        XCTAssertTrue(BrokerageScan.pasted("Betashares Direct\nCash\nA$25\nHOLDINGS\nABC|A$100").total.isEmpty)
        let groups = [["Unrealized P&L"],["Instrument","Mkt Val ↑","Position"],
                      ["XYZ ABC","20 2","1","5%"],["Cash Balances"]]
        let ib = BrokerageScan.parse(groups.enumerated().flatMap { i, row in
            row.enumerated().map { j, part in
                BrokerageScan.Cell(text: part, box: CGRect(x: [0.03,0.42,0.72,0.85][j], y: 0.9-Double(i)*0.1, width: 0.1, height: 0.03))
            }
        })
        XCTAssertEqual(ib.positions.first?.quantity,"2")
        XCTAssertEqual(ib.positions.first?.value,"20")
        XCTAssertTrue(ib.total.isEmpty && ib.currency.isEmpty)
    }

    func testIndividualAccountCoverage() throws {
        var a = parse(layouts[0])
        a.account = "U1"
        a.currency = "AUD"
        a.checked = true
        a.individual = true
        var b = a
        func export() throws -> String {
            try BrokerageScan.snapshot([a,b], date: "2025-02-01", rates: [:], fxDate: "", source: "")
        }
        XCTAssertThrowsError(try export())
        b.account = "U2"
        XCTAssertTrue(try export().contains("individual"))
        b.individual = false
        b.combined = true
        XCTAssertThrowsError(try export())
        b.broker = "Other"
        b.other = "My IBKR"
        XCTAssertThrowsError(try export())
    }
}
