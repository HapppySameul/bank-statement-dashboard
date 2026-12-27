import CoreGraphics
import CoreText
import Foundation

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

    static func pdf(mismatchedBalance: Bool = false, account: String = "99001234") -> Data {
        let output = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let consumer = CGDataConsumer(data: output)!
        let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
        let font = CTFontCreateWithName("Helvetica" as CFString, 10, nil)
        func text(_ value: String, _ x: CGFloat, _ y: CGFloat) {
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: value, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            )
            context.textPosition = CGPoint(x: x, y: box.height - y)
            CTLineDraw(line, context)
        }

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
        context.closePDF()
        return output as Data
    }
}
