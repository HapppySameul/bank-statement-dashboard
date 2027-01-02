import Foundation

struct BrokerageHolding: Codable, Equatable, Sendable {
    let symbol: String
    let quantity: Decimal
    let marketValueCents: Int64
    var exchange: String? = nil
    var price: Decimal? = nil

    var unitPrice: Decimal? {
        if let price { return price }
        guard quantity != 0 else { return nil }
        return Decimal(marketValueCents) / 100 / quantity
    }
}

struct BrokerageStatement: Codable, Equatable, Sendable {
    let accountID: String
    let accountLabel: String
    let start: String
    let end: String
    let currency: String
    let openingCents: Int64
    let closingCents: Int64
    let cashCents: Int64
    let holdings: [BrokerageHolding]
    let checks: [String]
    static let ibkrChecks = ["NAV asset totals", "NAV movement reconciliation", "Consolidated stock positions"]
    static let betaChecks = ["Account value movement", "Closing holdings plus cash", "Transaction totals and transfers"]
    static let csvChecks = ["CSV point-in-time valuation", "Units × price", "Positions + cash"]
}

enum BrokerageStatementReader {
    typealias Layout = PDFStatementLayout

    static func readBetashares(_ layout: Layout) throws -> BrokerageStatement {
        try layout.verifyPageNumbers()
        let period = try Layout.period(layout.rawPages[0])
        let account = try layout.accountNumber(for: "Betashares Direct")
        let identity = Layout.identity("Betashares Direct", account)
        var components: [String: Int64] = [:]
        var accountSummary = false
        for row in layout.pages[0] {
            let label = row.text(from: 0, to: 450).lowercased()
            if label.hasPrefix("opening balance") { accountSummary = true }
            guard accountSummary else { continue }
            let values = amounts(row, from: 450)
            guard !values.isEmpty else { continue }
            let key = label.hasPrefix("opening balance") ? "opening" : label.hasPrefix("closing balance") ? "closing" : label
            guard values.count == 1, components[key] == nil else { throw ImportError.missing("a unique Betashares summary value") }
            components[key] = values[0]
            if key == "closing" { break }
        }
        guard let opening = components["opening"], let closing = components["closing"],
              let deposits = components["deposits into the cash account"],
              let withdrawals = components["withdrawals from the cash account"] else { throw ImportError.missing("Betashares opening, closing, deposit or withdrawal totals") }
        let movement = components.filter { $0.key != "closing" }.values.reduce(0, +)
        guard movement == closing else {
            throw ImportError.mismatch("Betashares closing balance", movement, closing)
        }

        enum Section { case other, holdings, transactions }
        var section = Section.other
        var holdings: [BrokerageHolding] = []
        var netHoldings: Int64 = 0
        var cash: [Int64]?
        var total: [Int64]?
        var activityTotal: [Int64]?
        var activity = [Int64](repeating: 0, count: 3)
        var transfers: [String: Int64] = [:]
        for row in layout.pages.joined() {
            let label = row.text.lowercased()
            if label.hasPrefix("account value as at") { section = .holdings }
            if label == "transaction list" { section = .transactions; continue }
            let values = amounts(row, from: 350)
            switch section {
            case .other: continue
            case .holdings:
                if label.hasPrefix("cash account ") {
                    guard values.count == 3, cash == nil else { throw ImportError.missing("Betashares gross, cost and net cash") }
                    cash = values
                } else if label.hasPrefix("total account value") {
                    guard values.count == 2, total == nil else { throw ImportError.missing("both printed Betashares account totals") }
                    total = values
                    section = .other
                } else if let symbol = Layout.matches(#"\(([A-Z0-9.]+)\)"#, in: row.text(from: 0, to: 250),
                                                       options: []).first?.groups[1], !values.isEmpty {
                    guard values.count == 3,
                          let quantity = row.words.filter({ (250..<310).contains($0.left) })
                            .compactMap({ number($0.text) }).first else { throw ImportError.missing("the Betashares position quantity or valuation columns") }
                    guard near(values[0] - abs(values[1]), values[2]) else { throw ImportError.unreconciled }
                    netHoldings += values[2]
                    holdings.append(.init(symbol: symbol, quantity: quantity, marketValueCents: values[0]))
                }
            case .transactions:
                if let token = row.words.first?.text,
                   !Layout.matches(#"^\d{2}/\d{2}/\d{4}$"#, in: token).isEmpty {
                    guard try Layout.transactionDay(token, period: period) != nil,
                          values.count == 3 else { throw ImportError.missing("the Betashares transaction date or three amount columns") }
                    guard near(values[0] - abs(values[1]), values[2]) else { throw ImportError.unreconciled }
                    for index in activity.indices { activity[index] += values[index] }
                    let name = row.text(from: 95, to: 160).lowercased()
                    if name == "deposit" || name == "withdrawal" { transfers[name, default: 0] += values[0] }
                } else if label.hasPrefix("total"), values.count == 3 {
                    guard activityTotal == nil else { throw ImportError.missing("a unique Betashares activity total") }
                    activityTotal = values
                    section = .other
                }
            }
        }
        guard let cash, let total, let activityTotal else { throw ImportError.missing("Betashares cash, closing holdings or transaction totals") }
        guard (near(total[0], closing) || near(total[1], closing)),
              near(cash[0] + holdings.map(\.marketValueCents).reduce(0, +), total[0]),
              near(cash[2] + netHoldings, total[1]),
              activity == activityTotal, transfers["deposit", default: 0] == deposits,
              transfers["withdrawal", default: 0] == withdrawals else { throw ImportError.unreconciled }
        return BrokerageStatement(accountID: identity.id, accountLabel: identity.label, start: period.start,
                                  end: period.end, currency: "AUD", openingCents: opening, closingCents: closing,
                                  cashCents: cash[0], holdings: holdings,
                                  checks: BrokerageStatement.betaChecks)
    }

    static func readIBKR(_ layout: Layout) throws -> BrokerageStatement {
        try layout.verifyPageNumbers()
        let cover = layout.pages[0]
        let text = cover.map(\.text).joined(separator: "\n")
        let datesPattern = #"(?m)^(?:MTM Summary|Activity Statement)\s*\n([A-Za-z]+ \d{1,2}, \d{4} - [A-Za-z]+ \d{1,2}, \d{4})"#
        func uniqueField(_ pattern: String) -> String? {
            let matches = Set(Layout.matches(pattern, in: text).map { $0.groups[1] })
            return matches.count == 1 ? matches.first : nil
        }
        guard let interval = uniqueField(datesPattern) else {
            throw ImportError.missing("the Interactive Brokers reporting period")
        }
        guard let account = uniqueField(#"(?m)^Account\s+(U\d+)\b"#) else {
            throw ImportError.missingAccount
        }
        guard let currency = uniqueField(#"(?m)^Base Currency\s+([A-Z]{3})\b"#) else {
            throw ImportError.missing("the IBKR base currency")
        }
        guard currency == "USD" else { throw ImportError.unsupportedCurrency }
        // The MTM cover has two independent tables side-by-side. Preserve
        // the NAV and cash-flow columns separately instead of reading across.
        let lines: [String]
        if let title = cover.firstIndex(where: { $0.text.hasPrefix("Net Asset Value") }),
           let ending = cover.firstIndex(where: { $0.text.contains("Ending Value") }), ending > title,
           let side = cover[title...ending].first(where: { $0.text.contains("Starting Value") }),
           let sideStart = side.words.first(where: { $0.text == "Starting" })?.left, sideStart > 550 {
            let section = cover[title...ending]
            var normalized = ["Net Asset Value", "Change"]
            for row in section {
                let tokens = row.words.filter { $0.left < 565 }.map(\.text)
                if tokens.starts(with: ["Time", "Weighted"]) { break }
                guard tokens.count >= 6, tokens.suffix(5).allSatisfy({ money($0) != nil }) else { continue }
                normalized.append(tokens.dropLast(5).joined(separator: " "))
                normalized.append(contentsOf: tokens.suffix(5))
            }
            normalized.append("Time Weighted Rate of Return")
            var started = false
            for row in section {
                let cells = row.words.filter { $0.left >= 565 }.map(\.text)
                if cells.starts(with: ["Starting", "Value"]) { started = true }
                guard started, !cells.isEmpty else { continue }
                guard cells.count > 1, let amount = cells.last, money(amount) != nil else {
                    throw ImportError.missing("an IBKR NAV movement amount")
                }
                normalized.append(cells.dropLast().joined(separator: " "))
                normalized.append(amount)
            }
            lines = normalized
        } else {
            lines = layout.rawPages[0].split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        let format = StatementDate.formatter("MMMM d, yyyy")
        let iso = StatementDate.formatter("yyyy-MM-dd")
        let dates = interval.components(separatedBy: " - ").compactMap { format.date(from: $0) }
        guard dates.count == 2, dates[0] <= dates[1],
              let navStart = lines.firstIndex(of: "Net Asset Value"),
              let navEnd = lines.firstIndex(of: "Time Weighted Rate of Return"), navStart < navEnd,
              let change = lines[navStart..<navEnd].firstIndex(of: "Change"),
              let movementStart = lines[navEnd...].firstIndex(of: "Starting Value"),
              let movementEnd = lines[movementStart...].firstIndex(of: "Ending Value"), movementEnd + 1 < lines.count,
              (navEnd - change - 1).isMultiple(of: 6), (movementEnd - movementStart).isMultiple(of: 2)
        else { throw ImportError.missing("IBKR’s NAV columns and starting/ending value rows") }

        var nav: [String: (prior: Int64, current: Int64)] = [:]
        for index in stride(from: change + 1, to: navEnd, by: 6) {
            let values = lines[(index + 1)...(index + 5)].compactMap(money)
            let key = lines[index]
            guard values.count == 5, nav[key] == nil else { throw ImportError.missing("five values for each IBKR asset class") }
            guard near(values[1] + values[2], values[3]), near(values[3] - values[0], values[4]) else {
                throw ImportError.unreconciled
            }
            nav[key] = (values[0], values[3])
        }
        guard let total = nav.removeValue(forKey: "Total"), let cash = nav["Cash"], let stock = nav["Stock"] else {
            throw ImportError.missing("IBKR’s cash, stock or NAV total")
        }
        guard near(nav.values.map(\.prior).reduce(0, +), total.prior),
              near(nav.values.map(\.current).reduce(0, +), total.current) else { throw ImportError.unreconciled }

        var movements: [String: Int64] = [:]
        for index in stride(from: movementStart, through: movementEnd, by: 2) {
            let key = lines[index]
            guard let value = money(lines[index + 1]), movements[key] == nil else { throw ImportError.missing("an IBKR account movement") }
            movements[key] = value
        }
        guard let starting = movements["Starting Value"], let ending = movements.removeValue(forKey: "Ending Value"),
              near(starting, total.prior), near(ending, total.current),
              near(movements.values.reduce(0, +), total.current) else { throw ImportError.unreconciled }

        var inPositions = false
        var positionCurrency: String?
        var printedStock: Int64?
        var holdings: [BrokerageHolding] = []
        for row in layout.pages.joined() {
            if row.text.hasPrefix("Positions and Mark-to-Market Profit and Loss") { inPositions = true }
            guard inPositions else { continue }
            if ["USD", "AUD", "CNY", "EUR", "GBP", "HKD", "CAD", "JPY", "CHF", "NZD", "SGD"].contains(row.text) {
                positionCurrency = row.text
            }
            if row.text.hasPrefix("Total Stocks") {
                let values = row.words.dropFirst(2).compactMap { money($0.text) }
                guard values.count == 7 else { throw ImportError.missing("the seven IBKR stock total columns") }
                printedStock = values[1]
                break
            }
            guard let first = row.words.first, first.left <= 40,
                  !Layout.matches(#"^[A-Z0-9.\-]{1,15}$"#, in: first.text, options: []).isEmpty else { continue }
            // Some descriptions contain digits. Read the fixed numeric tail
            // only on consolidated rows, never the indented account detail.
            let tail = row.words.suffix(11)
            let values = tail.filter { number($0.text) != nil }.map(\.text)
            if values.count == 11 {
                guard positionCurrency == "USD" else { throw ImportError.unsupportedCurrency }
                guard let quantity = number(values[1]), let price = number(values[3]), let marketValue = money(values[5]) else {
                    throw ImportError.missing("the IBKR holding quantity or market value")
                }
                guard price >= 0, abs(quantity * price * 100 - Decimal(marketValue)) <= 1 else {
                    throw ImportError.missing("matching IBKR ending units, price and market value for " + first.text)
                }
                holdings.append(.init(symbol: first.text, quantity: quantity, marketValueCents: marketValue, price: price))
            }
        }
        guard let printedStock, !holdings.isEmpty else { throw ImportError.missing("consolidated IBKR positions and Total Stocks") }
        let calculatedStock = holdings.map(\.marketValueCents).reduce(0, +)
        guard near(calculatedStock, printedStock) else {
            throw ImportError.mismatch("IBKR stock positions", calculatedStock, printedStock)
        }
        guard near(printedStock, stock.current) else {
            throw ImportError.mismatch("IBKR stocks against NAV", printedStock, stock.current)
        }
        let identity = Layout.identity("Interactive Brokers", account)
        return BrokerageStatement(accountID: identity.id, accountLabel: identity.label, start: iso.string(from: dates[0]),
                                  end: iso.string(from: dates[1]), currency: "USD", openingCents: total.prior,
                                  closingCents: total.current, cashCents: cash.current, holdings: holdings,
                                  checks: BrokerageStatement.ibkrChecks)
    }

    private static func amounts(_ row: Layout.Line, from: CGFloat) -> [Int64] {
        row.words.filter { $0.left >= from }.compactMap { Layout.cents($0.text) }
    }

    private static func number(_ value: String) -> Decimal? {
        if value == "-" { return 0 }
        let clean = value.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: "")
        let signed = clean.hasPrefix("(") && clean.hasSuffix(")") ? "-" + clean.dropFirst().dropLast() : clean
        guard signed.range(of: #"^[+-]?\d{1,11}(?:\.\d{1,10})?$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: signed, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func money(_ value: String) -> Int64? {
        guard let amount = number(value) else { return nil }
        let scaled = amount * 100
        let cents = NSDecimalNumber(decimal: scaled).int64Value
        return Decimal(cents) == scaled ? cents : nil
    }

    private static func near(_ first: Int64, _ second: Int64) -> Bool { abs(first - second) <= 1 }
}
