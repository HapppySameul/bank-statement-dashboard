import Foundation

// For single-account AUD exports with labelled summaries and a signed amount column.
// Consume every line. Never infer the direction of a payment from a balance delta.
enum SemanticStatement {
    typealias Layout = PDFStatementLayout

    private static func header(_ line: Layout.Line) -> Bool {
        let labels = line.words.map { $0.text.lowercased() }
        return labels.count == 4 && ["date","posted"].contains(labels[0])
            && ["memo","description","details","narrative"].contains(labels[1])
            && ["change","amount","movement"].contains(labels[2]) && labels[3] == "balance"
    }

    private static func money(_ token: String, signed: Bool = false) -> Int64? {
        let sign = signed ? #"^[+-]"# : #"^[+-]?"#
        guard !Layout.matches(sign + #"\$?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)\.[0-9]{2}$"#, in: token).isEmpty else { return nil }
        return Layout.cents(token)
    }

    private struct Summary {
        let bank: String
        let account: String
        let period: Layout.Period
        let opening, closing, credits, debits: Int64
        let count: Int

        init(_ lines: ArraySlice<Layout.Line>) throws {
            var fields = [String:String]()
            let keys = ["bank","account number","currency","period","opening balance","closing balance",
                        "total credits","total debits","transactions"]
            for line in lines {
                let parts = line.text.components(separatedBy: ":").map { $0.trimmingCharacters(in: .whitespaces) }
                let key = parts[0].lowercased()
                guard parts.count == 2, keys.contains(key) else { throw ImportError.missing("the statement summary on page 1") }
                guard fields[key] == nil else { throw ImportError.missing("a unique \(key) on page 1") }
                fields[key] = parts[1]
            }
            func field(_ key: String, _ pattern: String) throws -> String {
                guard let value = fields[key], !Layout.matches("^" + pattern + "$", in: value).isEmpty else {
                    throw ImportError.missing("the \(key) on page 1")
                }
                return value
            }
            func amount(_ key: String) throws -> Int64 {
                guard let value = money(fields[key] ?? "") else { throw ImportError.missing("the \(key) on page 1") }
                return value
            }
            let issuer = try field("bank", #"(?:ING Bank \(Australia\)|ING|[A-Za-z][A-Za-z &'-]{1,48} Bank)"#).uppercased()
            let aliases = ["ING BANK (AUSTRALIA)": "ING", "ING BANK": "ING", "ING": "ING",
                           "COMMONWEALTH BANK": "CBA", "WESTPAC BANK": "WESTPAC",
                           "NATIONAL AUSTRALIA BANK": "NAB", "ANZ BANK": "ANZ",
                           "BENDIGO BANK": "BENDIGO", "MACQUARIE BANK": "MACQUARIE",
                           "HSBC BANK": "HSBC", "UP BANK": "UP", "SUNCORP BANK": "SUNCORP"]
            if let known = aliases[issuer] {
                bank = known
            } else {
                guard RetailBankProfiles.detect(issuer + "\nStatement").map({ $0 == issuer }) ?? true,
                      Layout.matches(#"\b(?:ING|HSBC|BOQ|ANZ|NAB|COMMONWEALTH)\b"#, in: issuer).isEmpty
                else { throw ImportError.missing("an unambiguous bank name on page 1") }
                bank = issuer
            }
            account = try field("account number", #"[0-9]{8,16}"#)
            guard try field("currency", "[A-Z]{3}").uppercased() == "AUD" else { throw ImportError.unsupportedCurrency }
            let day = #"[0-9]{2}/[0-9]{2}/[0-9]{4}"#
            period = try Layout.period("Period: " + field("period", day + #" (?:to|[-–]) "# + day))
            opening = try amount("opening balance")
            closing = try amount("closing balance")
            credits = try amount("total credits")
            debits = try amount("total debits")
            guard credits >= 0, debits >= 0 else { throw ImportError.missing("unsigned credit and debit totals") }
            guard let n = Int(try field("transactions", "[1-9][0-9]{0,5}")) else { throw ImportError.incomplete }
            count = n
        }
    }

    struct AccountCheck: Sendable {
        let bank: String
        let id: String

        func matches(_ input: String) -> Bool {
            Layout.identity(bank, input).id == id
        }
    }

    static func read(_ layout: Layout) throws -> (Statement, AccountCheck?)? {
        guard let first = layout.pages.first, let start = first.firstIndex(where: header),
              first.prefix(start).contains(where: { $0.text.lowercased().hasPrefix("bank:") }) else { return nil }
        try layout.verifyPageNumbers()
        let summary = try Summary(first[..<start])
        var transactions = [Transaction]()
        var running = summary.opening
        var credits: Int64 = 0, debits: Int64 = 0
        for (index, page) in layout.pages.enumerated() {
            let number = index + 1
            // A dropped or duplicated PDFKit selection must not hide a conflicting field.
            let raw = layout.rawPages[index].filter { !$0.isWhitespace }.sorted()
            guard raw == page.flatMap({ $0.text.filter { !$0.isWhitespace } }).sorted() else {
                throw ImportError.missing("all printed text in the columns on page \(number)")
            }
            let table = page.dropFirst(index == 0 ? start : 0)
            guard let heading = table.first, header(heading), table.count >= 3 else {
                throw ImportError.missing("the transaction headings and rows on page \(number)")
            }
            guard table.last?.text.lowercased() == "page \(number) of \(layout.pages.count)" else {
                throw ImportError.invalidPages(number)
            }
            let columns = heading.words
            for row in table.dropFirst().dropLast() {
                let words = row.words
                guard words.count >= 4, let day = words.first, let balance = words.last,
                      !Layout.matches(#"^[0-9]{2}/[0-9]{2}/[0-9]{4}$"#, in: day.text).isEmpty,
                      let date = try? Layout.transactionDay(day.text, period: summary.period),
                      date >= (transactions.last?.date ?? summary.period.start) else {
                    throw ImportError.missing("a complete dated transaction on page \(number)")
                }
                let amount = words[words.count - 2]
                let details = words.dropFirst().dropLast(2)
                guard abs(day.left - columns[0].left) <= 10,
                      abs(words[1].left - columns[1].left) <= 10,
                      abs(amount.left - columns[2].left) <= 10,
                      abs(balance.left - columns[3].left) <= 10,
                      details.allSatisfy({ $0.right < amount.left && Layout.amounts($0.text).isEmpty }),
                      let cents = money(amount.text, signed: true), cents != 0,
                      let printed = money(balance.text) else {
                    throw ImportError.missing("one description, signed amount and balance per row on page \(number)")
                }
                running += cents
                guard running == printed else { throw ImportError.mismatch("Running balance on page \(number)", running, printed) }
                credits += max(cents, 0)
                debits -= min(cents, 0)
                transactions.append(Transaction(date: date, description: details.map(\.text).joined(separator: " "),
                                                cents: cents, balanceCents: printed, sourcePage: number))
                guard transactions.count <= summary.count else { throw ImportError.missing("a matching transaction count on page 1") }
            }
        }
        guard transactions.count == summary.count else { throw ImportError.missing("a matching transaction count on page 1") }
        for (label, actual, expected) in [("Credits", credits, summary.credits), ("Debits", debits, summary.debits),
                                           ("Closing balance", running, summary.closing)] where actual != expected {
            throw ImportError.mismatch(label, actual, expected)
        }
        let identity = Layout.identity(summary.bank, summary.account)
        let result = Statement(accountID: identity.id, accountLabel: identity.label, start: summary.period.start,
                         end: summary.period.end, openingCents: summary.opening, closingCents: running,
                         transactions: transactions)
        let check = layout.scannedPages.contains(1) ? AccountCheck(bank: summary.bank, id: identity.id) : nil
        return (result, check)
    }
}
