import Foundation

/// Single account, single currency. Every line repeats the statement totals.
/// Restrict the grammar to plain cells so a quoted comma cannot shift a column.
enum BrokerageCSV {
    static let header = "Broker,Account,AsOf,Currency,Exchange,Symbol,Units,Price,Value,Cash,Total"
    static let example = "IBKR,U1234567,2025-03-31,USD,NYSE ARCA,VOO,2,40.25,80.50,10.00,90.50"

    static func read(_ data: Data, now: Date = Date()) throws -> BrokerageStatement {
        guard data.count <= 1_000_000 else { throw ImportError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw ImportError.missing("a UTF-8 positions CSV") }
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        while lines.last == "" { lines.removeLast() }
        guard (2...2001).contains(lines.count), lines[0] == header || lines[0] == "\u{FEFF}" + header else {
            throw ImportError.missing("a positions CSV with 1–2,000 rows and header " + header)
        }
        func valid(_ value: String, _ regex: String) -> Bool {
            value.range(of: "\\A" + regex + "\\z", options: .regularExpression) != nil
        }
        func decimal(_ value: String) -> Decimal? {
            Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
        }
        func money(_ value: String) -> Int64? {
            guard valid(value, #"-?[0-9]{1,11}(?:\.[0-9]{1,2})?"#), let number = decimal(value) else { return nil }
            return NSDecimalNumber(decimal: number * 100).int64Value
        }
        var rows: [[String]] = []
        for (index, line) in lines.enumerated().dropFirst() {
            let fields = line.components(separatedBy: ",")
            guard fields.count == 11, line.utf8.count < 512 else {
                throw ImportError.missing("11 unquoted CSV columns on line \(index + 1)")
            }
            rows.append(fields)
        }
        let first = rows[0]
        let broker: String
        switch (first[0], first[3]) {
        case ("IBKR", "USD") where valid(first[1], "U[0-9]{5,16}"): broker = "Interactive Brokers"
        case ("Betashares", "AUD") where valid(first[1], "[0-9]{6,20}"): broker = "Betashares Direct"
        default: throw ImportError.missing("IBKR with U account and USD, or Betashares with numeric account and AUD")
        }
        let format = StatementDate.formatter("yyyy-MM-dd")
        guard let date = format.date(from: first[2]), format.string(from: date) == first[2], date <= now,
              let cash = money(first[9]), let total = money(first[10]) else {
            throw ImportError.missing("a valid YYYY-MM-DD as-of date, cash and total")
        }
        var holdings: [BrokerageHolding] = []
        var seen = Set<String>()
        var calculated = cash
        for (index, row) in rows.enumerated() {
            guard row.prefix(4) == first.prefix(4), row.suffix(2) == first.suffix(2),
                  valid(row[4], "[A-Z][A-Z0-9]{1,11}(?: [A-Z0-9]{1,8})?"), valid(row[5], #"[A-Z0-9][A-Z0-9.\-]{0,14}"#),
                  valid(row[6], #"[0-9]{1,11}(?:\.[0-9]{1,10})?"#),
                  valid(row[7], #"[0-9]{1,11}(?:\.[0-9]{1,10})?"#),
                  let units = decimal(row[6]), units > 0, let price = decimal(row[7]), price > 0,
                  let value = money(row[8]), value > 0 else {
                throw ImportError.missing("consistent statement fields, exchange, ticker and positive quantities, prices and values on CSV line \(index + 2)")
            }
            let aliases = ["XASX": "ASX", "ARCX": "NYSE ARCA", "ARCA": "NYSE ARCA",
                           "NYSEARCA": "NYSE ARCA", "XNAS": "NASDAQ", "XETR": "XETRA"]
            let exchange = aliases[row[4]] ?? row[4]
            let symbol = exchange == "ASX" && row[5].hasSuffix(".AX") ? String(row[5].dropLast(3)) : row[5]
            guard !symbol.isEmpty, seen.insert(exchange + ":" + symbol).inserted else {
                throw ImportError.missing("unique positions. Consolidate duplicate rows for \(row[4]):\(row[5])")
            }
            var exact = units * price * 100
            var rounded = Decimal()
            NSDecimalRound(&rounded, &exact, 0, .plain)
            guard rounded == Decimal(value) else {
                throw ImportError.missing("matching units × price and value on CSV line \(index + 2)")
            }
            calculated += value
            holdings.append(.init(symbol: symbol, quantity: units, marketValueCents: value, exchange: exchange, price: price))
        }
        guard calculated == total else { throw ImportError.mismatch("CSV positions plus cash", calculated, total) }
        let identity = PDFStatementLayout.identity(broker, first[1])
        return BrokerageStatement(accountID: identity.id, accountLabel: identity.label, start: first[2], end: first[2],
                                  currency: first[3], openingCents: total, closingCents: total, cashCents: cash,
                                  holdings: holdings, checks: ["CSV point-in-time valuation", "Units × price", "Positions + cash"])
    }
}

extension BrokerageStatement {
    func validateImport(against ledger: Ledger) throws {
        let format = StatementDate.formatter("yyyy-MM-dd")
        guard let endDate = format.date(from: end), format.string(from: endDate) == end, endDate <= Date() else {
            throw ImportError.missing("an as-of date on or before today")
        }
        guard !checks.isEmpty, !accountID.isEmpty, start <= end,
              Set(holdings.map { ($0.exchange ?? "") + ":" + $0.symbol }).count == holdings.count,
              holdings.allSatisfy({ $0.marketValueCents == 0 || ($0.quantity > 0 && $0.marketValueCents > 0) || ($0.quantity < 0 && $0.marketValueCents < 0) }) else {
            throw ImportError.missing("unambiguous positions. Choose a consolidated statement with one row per listing")
        }
        guard !ledger.brokerageStatements.contains(where: {
            $0.accountID == accountID && $0.start <= end && start <= $0.end
        }) else { throw ImportError.overlap }
    }
}
