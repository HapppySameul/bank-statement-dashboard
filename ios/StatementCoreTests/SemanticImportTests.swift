import XCTest
import PDFKit
import Vision
@testable import StatementCore

final class SemanticImportTests: XCTestCase {
    func testChangedLayout() throws {
        let s = try StatementImporter.read(ExampleStatement.shifted())
        XCTAssertEqual(s.accountID, try StatementImporter.read(ExampleStatement.orangeEveryday()).accountID)
        XCTAssertEqual(s.start, "2025-04-01")
        XCTAssertEqual(s.end, "2025-04-30")
        XCTAssertEqual(s.openingCents, 10000)
        XCTAssertEqual(s.closingCents, 10500)
        XCTAssertEqual(s.transactions.map(\.cents), [1000,-500])
        XCTAssertEqual(s.transactions.map(\.sourcePage), [1,2])
        XCTAssertEqual(s.transactions.map(\.description), ["Deposit","Coffee"])
        var ledger = Ledger()
        XCTAssertEqual(try ledger.add(s), .added)
        XCTAssertEqual(try ledger.add(s), .duplicate)
    }

    func testUnfamiliar() throws {
        let s = try StatementImporter.read(ExampleStatement.shifted(bank: "Harbour Bank", pages: 1))
        XCTAssertEqual(s.accountLabel, "HARBOUR BANK ••6789")
        XCTAssertEqual(s.transactions.map(\.balanceCents), [11000,10500])
    }

    func testRejectsUncertainOrIncomplete() throws {
        for data in [ExampleStatement.shifted(change: "5.00"), ExampleStatement.shifted(change: "+5.00"),
                     ExampleStatement.shifted(balance: "104.00"), ExampleStatement.shifted(extra: "Account number: 987654321"),
                     ExampleStatement.shifted(duplicate: true), ExampleStatement.shifted(total: 4),
                     ExampleStatement.shifted(currency: "USD"), ExampleStatement.shifted(extra: "02/04/2025 Lost +2.00")] {
            XCTAssertThrowsError(try StatementImporter.read(data))
        }
        let pdf = try XCTUnwrap(PDFDocument(data: ExampleStatement.shifted()))
        pdf.removePage(at: 1)
        XCTAssertThrowsError(try StatementImporter.read(XCTUnwrap(pdf.dataRepresentation())))
    }

    func testRecognizedHeadingsStillRequireWholeTable() throws {
        XCTAssertThrowsError(try StatementImporter.read(ExampleStatement.shifted(total: 5, standard: true)))
        XCTAssertThrowsError(try StatementImporter.read(ExampleStatement.shifted(standard: true, credit: "10.00")))
        let standard = try StatementImporter.read(ExampleStatement.shifted(standard: true))
        XCTAssertEqual(standard, try StatementImporter.read(ExampleStatement.shifted()))
    }

    func testIssuerIdentity() throws {
        XCTAssertThrowsError(try StatementImporter.read(ExampleStatement.shifted(bank: "Westpac Community Bank")))
        let bank = try StatementImporter.read(ExampleStatement.shifted(bank: "Commonwealth Bank"))
        XCTAssertEqual(bank.accountID, PDFStatementLayout.identity("CBA", "123456789").id)
        var ledger = Ledger()
        _ = try ledger.add(StatementImporter.read(ExampleStatement.orangeEveryday()))
        XCTAssertThrowsError(try ledger.add(StatementImporter.read(ExampleStatement.shifted())))
        XCTAssertEqual(ledger.statements.count, 1)
    }

    func testMixedScanAndText() throws {
        let data = ExampleStatement.shifted()
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        let raster = try XCTUnwrap(PDFDocument(data: ExampleStatement.rasterized(data)))
        pdf.removePage(at: 1)
        pdf.insert(try XCTUnwrap(raster.page(at: 1)), at: 1)
        let result = try StatementImporter.inspect(XCTUnwrap(pdf.dataRepresentation()), passwords: [])
        XCTAssertEqual(result.scannedPages, [2])
        guard case .bank(let rows) = result.statement else { return XCTFail() }
        XCTAssertEqual(rows, [try StatementImporter.read(data)])
    }

    func testConflictsAndRetry() throws {
        var ledger = Ledger()
        for bad in [ExampleStatement.shifted(change: "5.00"), ExampleStatement.shifted(balance: "105.01"),
                    ExampleStatement.shifted(extra: "Currency: USD"), ExampleStatement.shifted(extra: "Period: 01/03/2025 to 30/04/2025")] {
            XCTAssertThrowsError(try ledger.add(StatementImporter.readDocument(bad)))
            XCTAssertTrue(ledger.statements.isEmpty)
        }
        XCTAssertEqual(try ledger.add(StatementImporter.readDocument(ExampleStatement.shifted())), 1)
        XCTAssertEqual(try ledger.add(StatementImporter.readDocument(ExampleStatement.shifted(pages: 1))), 0)
        XCTAssertEqual(ledger.statements.first?.transactions.count, 2)
    }

    #if os(macOS)
    // Vision versions disagree on the isolated digit in "PAGE 1 OF 2". Check
    // synthetic print legibility independently of the parser, before importing.
    private func legibleScan() throws -> Data {
        for gap: CGFloat in [0, 60, 32, 18, 12] {
            let data = try ExampleStatement.scannedHarbourStatement(footerGap: gap)
            let pdf = try XCTUnwrap(PDFDocument(data: data))
            XCTAssertEqual(pdf.pageCount, 2)
            var legible = true
            var uncertainDigits = false
            for index in 0..<2 {
                let page = try XCTUnwrap(pdf.page(at: index))
                let box = page.bounds(for: .mediaBox)
                let target = box.applying(CGAffineTransform(scaleX: 2300 / box.height, y: 2300 / box.height)).size
                let image = page.thumbnail(of: target, for: .mediaBox)
                let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                request.recognitionLanguages = ["en-AU", "en-US"]
                try VNImageRequestHandler(cgImage: cg).perform([request])
                let observations = try XCTUnwrap(request.results)
                let footer = observations.filter { $0.boundingBox.midY < 0.15 }
                    .sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                    .compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                let uncertain = observations.compactMap { $0.topCandidates(1).first }
                    .contains { $0.confidence < 0.85 && $0.string.contains(where: \.isNumber) }
                if uncertain || footer.uppercased() != "PAGE \(index + 1) OF 2" {
                    print("Synthetic footer gap", gap, "page", index + 1, "footer", footer)
                    for item in observations where (item.topCandidates(1).first?.confidence ?? 1) < 0.85 {
                        print("Synthetic low confidence region", item.boundingBox)
                    }
                    uncertainDigits = uncertainDigits || uncertain
                    legible = false
                }
            }
            if uncertainDigits && gap == 0 {
                // The original print must stay pending if its digits are uncertain.
                XCTAssertThrowsError(try StatementImporter.inspect(data, passwords: [])) { error in
                    guard case ImportError.missing(let reason) = error,
                          reason.contains("confidently readable number") else { return XCTFail("Unexpected scan error \(error)") }
                }
            }
            if legible {
                print("Synthetic scan footer gap:", gap)
                return data
            }
        }
        throw ImportError.missing("legible synthetic page numbers")
    }
    #endif

    func testScanNeedsReview() throws {
        #if os(macOS)
        let scan = try legibleScan()
        #else
        let scan = try ExampleStatement.scannedHarbourStatement()
        #endif
        let result = try StatementImporter.inspect(scan, passwords: [])
        XCTAssertEqual(result.scannedPages, [1,2])
        let check = try XCTUnwrap(result.accountCheck)
        XCTAssertFalse(check.matches("923456789"))
        XCTAssertTrue(check.matches("123456789"))
        guard case .bank(let rows) = result.statement else { return XCTFail() }
        XCTAssertEqual(rows.first?.transactions.map(\.cents), [1000,-500])
    }
}
