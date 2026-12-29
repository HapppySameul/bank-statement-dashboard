import Foundation

enum StatementValuations {
    static func report(_ ledger: Ledger) -> [String: Any] {
        let bankAccounts = Dictionary(grouping: ledger.cashSnapshots, by: \.id)
        let brokerAccounts = Dictionary(grouping: ledger.brokerageStatements, by: \.accountID)
        let rates = ledger.usdToAUDByDate ?? [:]
        let brokerPeriods = ledger.brokerageStatements.sorted { ($0.end, $0.accountID, $0.start) > ($1.end, $1.accountID, $1.start) }
        let brokerIDs = Dictionary(uniqueKeysWithValues: brokerAccounts.keys.sorted().enumerated().map { ($1, $0) })
        let registered = brokerPeriods.map { item -> [String: Any] in
            ["coverage_id": brokerIDs[item.accountID] ?? 0, "reconciled": !item.checks.isEmpty,
             "account_label": item.accountLabel, "statement_start": item.start, "statement_end": item.end,
             "currency": item.currency, "closing_value": dollars(item.closingCents),
             "holding_count": item.holdings.count, "checks": item.checks]
        }

        // Keep one observation per calendar month, dated to the latest imported
        // PDF closing date in that month.
        var dates: [String: String] = [:]
        for day in ledger.cashSnapshots.map(\.date) + brokerPeriods.map(\.end) {
            let month = String(day.prefix(7))
            dates[month] = max(dates[month] ?? day, day)
        }
        var incomplete: [String] = []
        let months = dates.values.sorted().map { date -> [String: Any] in
            var cash: Int64 = 0
            var cashAccounts: [[String: Any]] = []
            for statements in bankAccounts.values {
                if let statement = statements.filter({ $0.date <= date }).max(by: { $0.date < $1.date }) {
                    cash += statement.cents
                    cashAccounts.append(["name": statement.name, "value": dollars(statement.cents),
                                         "date": statement.date])
                }
            }
            let brokers = brokerAccounts.values.compactMap { latest($0, by: date) }
            let recorded = brokers.compactMap { item in
                audValue(item.closingCents, for: item, rates: rates)
            }
            if recorded.count < brokers.count { incomplete.append(date) }
            let investments = recorded.reduce(0, +)
            return ["date": date, "cash": dollars(cash), "investments": investments,
                    "netWorth": dollars(cash) + investments, "hasAUD": !cashAccounts.isEmpty || !recorded.isEmpty,
                    "nativeCashAccounts": cashAccounts.sorted { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") }]
        }
        guard let last = dates.values.max() else {
            return ["available": false, "valuationSource": "statements",
                    "problems": ["Import bank or brokerage PDFs to see statement-date balances and investment holdings."]]
        }

        let latestBrokers = brokerAccounts.values.compactMap { latest($0, by: last) }.sorted { $0.accountLabel < $1.accountLabel }
        let holdings = latestBrokers.flatMap { statement -> [[String: Any]] in
            let positions: [[String: Any]] = statement.holdings.map { holding in
                var row: [String: Any] = [
                    "symbol": holding.symbol, "units": NSDecimalNumber(decimal: holding.quantity),
                    "statementValue": dollars(holding.marketValueCents), "account": statement.accountLabel,
                    "priceDate": statement.end, "currency": statement.currency
                ]
                if statement.currency != "AUD" {
                    row["audValue"] = audValue(holding.marketValueCents, for: statement, rates: rates)
                }
                return row
            }
            var cash: [String: Any] = ["symbol": "Broker cash", "statementValue": dollars(statement.cashCents),
                                       "account": statement.accountLabel, "priceDate": statement.end,
                                       "currency": statement.currency]
            if statement.currency != "AUD" {
                cash["audValue"] = audValue(statement.cashCents, for: statement, rates: rates)
            }
            // NAV can include accruals or a gross-to-net adjustment. Keep
            // the residual visible without assigning it to the cash balance.
            let residual = statement.closingCents - statement.cashCents
                - statement.holdings.map(\.marketValueCents).reduce(0, +)
            guard residual != 0 else { return positions + [cash] }
            var adjustment: [String: Any] = [
                "symbol": "Other closing value components", "statementValue": dollars(residual),
                "account": statement.accountLabel, "priceDate": statement.end, "currency": statement.currency
            ]
            if statement.currency != "AUD" {
                adjustment["audValue"] = audValue(residual, for: statement, rates: rates)
            }
            return positions + [cash, adjustment]
        }
        var problems: [String] = []
        if !incomplete.isEmpty {
            problems.append("Partial totals for " + incomplete.joined(separator: ", ") +
                            ". Unpriced brokerage balances are excluded. Add USD rates for the missing statement dates.")
        }
        // Expose all latest candidates so a conflicting close cannot silently
        // win by input order in the independent brokerage estimate.
        let failed = ledger.statements.filter { statement in
            statement.transactions.reduce(statement.openingCents) { $0 + $1.cents } != statement.closingCents
        }.map(Ledger.CashSnapshot.init)
        let bankCandidates = bankAccounts.keys.sorted().enumerated().flatMap { index, key -> [[String: Any]] in
            let rows = bankAccounts[key] ?? []
            let end = rows.map(\.date).max()
            return rows.filter { $0.date == end }.map {
                ["coverage_id": index, "account": $0.name, "statement_end": $0.date,
                 "currency": "AUD", "closing_balance": dollars($0.cents), "reconciled": !failed.contains($0)]
            }
        }
        return ["available": true, "bankCandidates": bankCandidates, "valuationSource": "statements", "months": months, "asOf": last,
                "investmentStatements": registered, "holdings": holdings, "problems": problems]
    }

    private static func latest(_ statements: [BrokerageStatement], by date: String) -> BrokerageStatement? {
        statements.filter { $0.end <= date }.max {
            ($0.end, $0.start) < ($1.end, $1.start)
        }
    }

    private static func audValue(_ cents: Int64, for statement: BrokerageStatement,
                                 rates: [String: Decimal]) -> Double? {
        if statement.currency == "AUD" { return dollars(cents) }
        guard statement.currency == "USD", let rate = rates[statement.end] else { return nil }
        var amount = Decimal(cents) * rate / 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &amount, 2, .bankers)
        return NSDecimalNumber(decimal: rounded).doubleValue
    }

    private static func dollars(_ cents: Int64) -> Double { Double(cents) / 100 }
}
