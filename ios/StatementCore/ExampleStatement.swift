import CoreGraphics
import CoreText
import Foundation
import PDFKit

enum ExampleStatement {
    static let portfolio: [String: Any] = [
        "available": true, "asOf": "2026-03-31", "holdingsAsOf": "2026-03-31", "problems": [],
        "months": [
            ["date": "2026-02-28", "cash": 1_000, "investments": 2_500, "netWorth": 3_500],
            ["date": "2026-03-31", "cash": 1_565, "investments": 2_575, "netWorth": 4_140,
             "cashAccounts": ["BOQ ••1234": 1_565], "savings": 565, "returns": 75]
        ],
        "years": ["2026": ["startDate": "2026-02-28", "endDate": "2026-03-31", "start": 3_500,
                            "end": 4_140, "savings": 565, "returns": 75, "partialStart": true]],
        "holdings": [["date": "2026-03-31", "symbol": "DEMO", "name": "Sample index fund", "units": 25,
                      "account": "Example broker", "price": 103, "currency": "AUD", "priceDate": "2026-03-31",
                      "valueAUD": 2_575]],
        "investmentStatements": [["reconciled": true, "account_label": "Example broker", "statement_start": "2026-03-01",
                                  "statement_end": "2026-03-31", "currency": "AUD", "closing_value": 2_575,
                                  "holding_count": 1, "checks": ["Closing balance reconciles"]]],
        "fx": ["CNY": ["date": "2026-03-31", "audRate": 4.65]]
    ]

    private static func document(fontSize: CGFloat = 10, emphasizeNumbers: Bool = false,
                                 _ draw: (CGContext, (String, CGFloat, CGFloat) -> Void) -> Void) -> Data {
        let output = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let consumer = CGDataConsumer(data: output)!
        let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let numeric = emphasizeNumbers ? CTFontCreateWithName("Menlo-Bold" as CFString, 18, nil) : font
        func text(_ value: String, _ x: CGFloat, _ y: CGFloat) {
            let emphasized = emphasizeNumbers && (value.hasPrefix("+") || value.hasPrefix("-"))
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: value, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): emphasized ? numeric : font])
            )
            context.textPosition = CGPoint(x: x, y: box.height - y)
            CTLineDraw(line, context)
        }

        draw(context, text)
        context.closePDF()
        return output as Data
    }

    #if os(macOS) || targetEnvironment(simulator)
    static func rasterized(_ data: Data) throws -> Data {
        guard let pdf = PDFDocument(data: data) else { throw ImportError.unreadable }
        let raster = PDFDocument()
        for index in 0..<pdf.pageCount {
            guard let original = pdf.page(at: index),
                  let page = PDFPage(image: original.thumbnail(of: CGSize(width: 1785, height: 2526), for: .mediaBox))
            else { throw ImportError.unreadable }
            raster.insert(page, at: index)
        }
        guard let result = raster.dataRepresentation() else { throw ImportError.unreadable }
        return result
    }

    static func scannedHarbourStatement(footerFont: String = "Helvetica", footerSize: CGFloat = 16) throws -> Data {
        // Distinguish signs and page digits in the raster artwork on older Vision versions.
        try rasterized(shifted(bank: "Harbour Bank", scanPrint: true,
                               footerFont: footerFont, footerSize: footerSize))
    }

    static func shifted(bank: String = "ING Bank (Australia)", change: String = "-5.00",
                        balance: String = "105.00", extra: String? = nil, pages: Int = 2,
                        duplicate: Bool = false, total: Int = 2, currency: String = "AUD", standard: Bool = false,
                        credit: String = "+10.00", scanPrint: Bool = false,
                        footerFont: String = "Helvetica", footerSize: CGFloat = 16) -> Data {
        document(fontSize: 16, emphasizeNumbers: scanPrint) { context, text in
            for page in 1...pages {
                context.beginPDFPage(nil)
                let fields = ["Bank: " + bank, "Account number: 123456789", "Currency: " + currency,
                              "Period: 01/04/2025 to 30/04/2025", "Opening balance: 100.00",
                              "Total credits: 10.00", "Total debits: 5.00", "Closing balance: 105.00",
                              "Transactions: " + String(total)] + (extra.map { [$0] } ?? [])
                if page == 1 {
                    // Keep labels and numbers in distinct OCR regions on scanned summaries.
                    for (i, field) in fields.enumerated() {
                        let y = 48 + CGFloat(i * 29)
                        if let colon = field.firstIndex(of: ":") {
                            text(String(field[...colon]), 35, y)
                            text(String(field[field.index(after: colon)...]).trimmingCharacters(in: .whitespaces), 224, y)
                        } else {
                            text(field, 35, y)
                        }
                    }
                }
                let x: [CGFloat] = page == 1 ? [35, 153, 327, 472] : [60, 185, 380, 490]
                func row(_ items: [String], _ y: CGFloat) {
                    for (i, value) in items.enumerated() { text(value, x[i], y) }
                }
                row(standard ? ["Date", "Details", "Amount", "Balance"] : ["Date", "Memo", "Change", "Balance"], 340)
                if page == 1 {
                    row(["02/04/2025", "Deposit", credit, "110.00"], 380)
                    if duplicate { row(["02/04/2025", "Deposit", credit, "110.00"], 400) }
                }
                if page == pages { row(["03/04/2025", "Coffee", change, balance], 430) }
                let footer = "Page " + String(page) + " of " + String(pages)
                if scanPrint {
                    let font = CTFontCreateWithName(footerFont as CFString, footerSize, nil)
                    let label = NSAttributedString(string: footer.uppercased(),
                                                   attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                    context.textPosition = CGPoint(x: 260, y: 62)
                    CTLineDraw(CTLineCreateWithAttributedString(label), context)
                } else {
                    text(footer, 260, 780)
                }
                context.endPDFPage()
            }
        }
    }

    static func orangeEveryday(account: String = "123456789", debit: String = "-1.25",
                               currency: String = "AUD") -> Data {
        document(fontSize: 9) { context, text in
            for page in 1...2 {
                context.beginPDFPage(nil)
                if page == 1 {
                    text("Client number: 44444444", 345, 40)
                    text("BSB number: 923 100", 345, 55)
                    text("Orange Everyday number: " + account, 345, 70)
                    text("Statement from: 01/04/2025 to 30/04/2025", 345, 85)
                    text("Currency: " + currency, 345, 100)
                    for (x, label, value) in [(39, "Opening balance", "$10.00"), (182, "Total money in", "$150.00"),
                                               (324, "Total money out", "$-2.50"), (471, "Closing balance", "$157.50")] {
                        text(label, CGFloat(x), 120)
                        text(value, CGFloat(x), 140)
                    }
                    text("Account name: Orange Everyday", 39, 170)
                }
                for (x, label) in [(39,"Date"), (104,"Details"), (294,"Money out $"), (390,"Money in $"), (478,"Balance $")] {
                    text(label, CGFloat(x), 200)
                }
                if page == 1 {
                    text("02/04/2025", 39, 230)
                    text("Salary deposit", 104, 230)
                    text("150.00", 390, 230)
                    text("160.00", 478, 230)
                }
                text("03/04/2025", 39, 250)
                text("Sample coffee", 104, 250)
                text(debit, 294, 250)
                text(page == 1 ? "158.75" : "157.50", 478, 250)
                text("Date 03/04/25 Card 0000", 104, 265)
                text("Page " + String(page) + " of 2", 39, 810)
                context.endPDFPage()
            }
        }
    }
    #endif

    static func pdf(mismatchedBalance: Bool = false, account: String = "99001234") -> Data {
        document { context, text in
            context.beginPDFPage(nil)
            let summary = [
                "Everyday Account Statement", "Statement period", "01 Mar 2026 - 31 Mar 2026",
                "Account summary", "Opening balance", "Total credits", "Total debits", "Closing balance",
                "$1,000.00", "$750.00", "$185.00", "$1,565.00",
                "Everyday Account", "Account name", "Account BSB", "Account number", "000-000", account,
                "Bank of Queensland Limited (BOQ)"
            ]
            for (index, line) in summary.enumerated() { text(line, 43, 60 + CGFloat(index) * 14) }
            text("Page 1 of 2", 43, 813)
            context.endPDFPage()

            context.beginPDFPage(nil)
            text("Date", 52, 100)
            text("Processed", 104, 100)
            text("Description", 180, 100)
            text("Debits ($)", 288, 100)
            text("Credits ($)", 388, 100)
            text("Balance ($)", 489, 100)

            let rows = [
                ("03-Mar", "Salary deposit", "", "750.00", "1,750.00"),
                ("05-Mar", "Neighbourhood Grocer", "-85.00", "", mismatchedBalance ? "1,664.99" : "1,665.00"),
                ("12-Mar", "Train and transport", "-100.00", "", "1,565.00")
            ]
            for (index, row) in rows.enumerated() {
                let y = 150 + CGFloat(index) * 30
                text(row.0, 52, y)
                text(row.0, 104, y)
                text(row.1, 180, y)
                text(row.2, 320, y)
                text(row.3, 420, y)
                text(row.4, 500, y)
            }
            text("Page 2 of 2", 43, 813)
            context.endPDFPage()
        }
    }
}
