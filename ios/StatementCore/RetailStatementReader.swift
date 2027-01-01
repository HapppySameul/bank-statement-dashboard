import Foundation

enum RetailStatementReader {
    typealias Layout = PDFStatementLayout

    private enum Total: CaseIterable {
        case opening, closing, debits, credits

        var pattern: String {
            switch self {
            case .opening: #"(?:opening|beginning|starting) balance"#
            case .closing: #"(?:closing|ending|end) balance"#
            case .debits: #"(?:total (?:debits|withdrawals|money out|payments)|withdrawals (?:&|and) debits|money out)"#
            case .credits: #"(?:total (?:credits|deposits|money in)|deposits (?:&|and) credits|money in)"#
            }
        }
    }

    private struct Table {
        let date: CGFloat
        let description: CGFloat
        let debit: CGFloat
        let credit: CGFloat?
        let balance: CGFloat?
        var amountStart: CGFloat { min(debit, credit ?? debit) }

        init?(_ line: Layout.Line) {
            var anchors: [String: CGFloat] = [:]
            for (index, word) in line.words.enumerated() {
                let token = word.text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":"))
                let next = index + 1 < line.words.count ? line.words[index + 1].text.lowercased() : ""
                if token == "date" { anchors["date"] = anchors["date"] ?? word.left }
                if ["transaction","description","details","particulars","narrative","reference","payee","activity","detail"].contains(token) {
                    anchors["description"] = anchors["description"] ?? word.left
                }
                if token == "account" && next == "activity" { anchors["description"] = word.left }
                if token == "money" && next == "in" { anchors["credit"] = word.left }
                if token == "money" && next == "out" { anchors["debit"] = word.left }
                if anchors["debit"] == nil, token.range(of: #"^(?:debits?(?:/withdrawals?)?|withdrawals?|out|dr|amount)(?:\(\$\))?$"#, options: .regularExpression) != nil {
                    anchors["debit"] = word.left
                }
                if anchors["credit"] == nil, token.range(of: #"^(?:credits?(?:/deposits?)?|deposits?|in|cr)(?:\(\$\))?$"#, options: .regularExpression) != nil {
                    anchors["credit"] = word.left
                }
                if token.range(of: #"^balance(?:\(\$\))?$"#, options: .regularExpression) != nil { anchors["balance"] = word.left }
            }
            guard let date = anchors["date"], let description = anchors["description"], let debit = anchors["debit"] else { return nil }
            let credit = anchors["credit"]
            let balance = anchors["balance"]
            let ordered = [date, description] + ([debit] + (credit.map { [$0] } ?? [])).sorted() + (balance.map { [$0] } ?? [])
            guard ordered == ordered.sorted(), Set(ordered).count == ordered.count else { return nil }
            self.date = date
            self.description = description
            self.debit = debit
            self.credit = credit
            self.balance = balance
        }

        func money(_ line: Layout.Line) -> [(word: Layout.Word, cents: Int64)] {
            var cells: [(word: Layout.Word, cents: Int64)] = []
            for (index, word) in line.words.enumerated() where word.right >= amountStart - 8 {
                guard var amount = Layout.cents(word.text) else { continue }
                if index + 1 < line.words.count {
                    let next = line.words[index + 1]
                    if next.left - word.right <= 12 && next.text.uppercased() == "DR" { amount = -abs(amount) }
                }
                cells.append((word, amount))
            }
            return cells
        }

        func dateText(_ line: Layout.Line) -> String { line.text(from: date - 6, to: description - 4) }

        func descriptionText(_ line: Layout.Line) -> String {
            let end = min(amountStart, money(line).first?.word.left ?? amountStart)
            return line.text(from: description - 4, to: end).trimmingCharacters(in: CharacterSet(charactersIn: " $"))
        }
    }

    private struct Pending {
        let date: String
        var descriptions: [String]
        var cells: [(word: Layout.Word, cents: Int64)]
        var y: CGFloat
    }

    private struct Page {
        let index: Int
        let lines: [Layout.Line]
    }

    static func read(_ layout: Layout, bank: String) throws -> [Statement] {
        if bank == "HSBC" { return try readHSBC(layout) }
        try layout.verifyPageNumbers()
        let first = layout.rawPages[0]
        if first.range(of: #"\b(?:home loan|residential invest(?:ment)? loan|credit card|loan)\s+statement\b|\bforeign currency account\b|\bcurrency\s*:\s*(?!AUD\b)[A-Z]{3}\b"#,
                       options: [.regularExpression, .caseInsensitive]) != nil { throw ImportError.unsupported }
        let period: Layout.Period
        do { period = try Layout.period(first, monthlyUp: bank == "UP") }
        catch { period = try Layout.period(layout.pages[0].map(\.text).joined(separator: "\n"), monthlyUp: bank == "UP") }
        let number: String
        let orange = bank == "ING" && first.localizedCaseInsensitiveContains("Orange Everyday number")
        if orange {
            // The client number identifies the customer, not the Orange Everyday account.
            let numbers = Set(Layout.matches(#"\bOrange Everyday number:\s*(\d{9})\b"#, in: layout.rawPages.joined(separator: "\n"))
                .map { $0.groups[1] })
            guard numbers.count == 1, let account = numbers.first,
                  !Layout.matches(#"\bBSB number:\s*923[ -]?100\b"#, in: first).isEmpty else {
                throw ImportError.missing("the ING Orange Everyday number and Australian BSB on page 1")
            }
            number = account
        } else {
            number = try layout.accountNumber(for: bank, allowUnnamed: bank == "ING")
        }
        let pages = layout.pages.enumerated().map { Page(index: $0.offset + 1, lines: $0.element) }
        if bank == "UP" && !pages.contains(where: { $0.lines.contains(where: { Table($0) != nil }) }) {
            return [try readGroupedUp(pages, period: period, account: number)]
        }
        return [try readTables(pages, period: period, bank: bank, account: number, orange: orange)]
    }

    private static func readHSBC(_ layout: Layout) throws -> [Statement] {
        struct Key: Hashable { let period: Layout.Period; let number: String }
        var groups: [Key: [Page]] = [:]
        var currentAccount: [Layout.Period: String] = [:]
        var latestPeriod: Layout.Period?
        var pagination: [Layout.Period: [(Int, Int)]] = [:]
        for (index, lines) in layout.pages.enumerated() where !lines.isEmpty {
            let text = layout.rawPages[index]
            if let parsed = try? Layout.period(text) { latestPeriod = parsed }
            guard let period = latestPeriod else { throw ImportError.missing("the first HSBC statement period on page \(index + 1)") }
            for match in Layout.matches(#"\bpage\s+(\d+)\s+of\s+(\d+)"#, in: text) {
                guard let page = Int(match.groups[1]), let count = Int(match.groups[2]) else { throw ImportError.missing("HSBC page numbering on PDF page \(index + 1)") }
                pagination[period, default: []].append((page, count))
            }
            var number = currentAccount[period] ?? ""
            var section: [Layout.Line] = []
            var header: Layout.Line?
            func appendSection() {
                if !section.isEmpty { groups[Key(period: period, number: number), default: []].append(Page(index: index + 1, lines: section)) }
            }
            for line in lines {
                if let account = Layout.matches(#"\bAccount\s+(\d{6,})\s+Currency\s+([A-Z]{3})\b"#, in: line.text).first?.groups {
                    guard account[2].uppercased() == "AUD" else { throw ImportError.unsupported }
                    appendSection()
                    number = account[1]
                    section = header.map { [$0] } ?? []
                } else if Table(line) != nil {
                    header = line
                    section.append(line)
                } else if header != nil {
                    section.append(line)
                }
            }
            appendSection()
            currentAccount[period] = number
        }
        for numbers in pagination.values {
            guard let count = numbers.first?.1, count == numbers.count,
                  numbers.enumerated().allSatisfy({ $0.offset + 1 == $0.element.0 && $0.element.1 == count }) else {
                throw ImportError.missing("an unbroken HSBC page sequence within each period")
            }
        }
        guard !groups.isEmpty else { throw ImportError.missing("HSBC’s account and transaction headers") }
        return try groups.sorted { $0.value[0].index < $1.value[0].index }.map { key, pages in
            try readTables(pages, period: key.period, bank: "HSBC", account: key.number)
        }.sorted { ($0.start, $0.accountID) < ($1.start, $1.accountID) }
    }

    private static func readTotals(_ pages: [Page]) -> [Total: [Int64]] {
        var totals: [Total: [Int64]] = [:]
        for page in pages {
            let rows = page.lines
            for (index, row) in rows.enumerated() {
                let text = row.text
                let lower = text.lowercased()
                let fields = Total.allCases.compactMap { field -> (Total, Int)? in
                    Layout.matches(field.pattern, in: text).first.map { (field, $0.range.location) }
                }
                if lower.contains("transaction totals") && lower.contains("closing balance") {
                    let values = Layout.amounts(text)
                    if values.count == 3 { for (field, value) in zip([Total.debits, .credits, .closing], values) { totals[field, default: []].append(value) } }
                } else if fields.count == 4 && index + 1 < rows.count {
                    let values = Layout.amounts(rows[index + 1].text)
                    if values.count == 4 {
                        for ((field, _), value) in zip(fields.sorted { $0.1 < $1.1 }, values) { totals[field, default: []].append(value) }
                    }
                } else if fields.count == 1 {
                    let field = fields[0].0
                    if let raw = Layout.matches(field.pattern + "(?:\\s+on\\s+" + Layout.datePart
                                              + #")?\s*:?\s*("# + Layout.money + #"|\bNil\b)"#, in: text).first?.groups[1],
                       let value = Layout.cents(raw) {
                        totals[field, default: []].append(value)
                    } else if lower.range(of: "^" + field.pattern + #"\s*:?$"#, options: .regularExpression) != nil,
                              index + 1 < rows.count, row.y - rows[index + 1].y <= 25,
                              let amount = Layout.cents(rows[index + 1].text) {
                        totals[field, default: []].append(amount)
                    }
                }
                if lower.contains("totals at end of period") {
                    var values = Layout.amounts(text)
                    if values.count != 3 && index + 2 < rows.count {
                        let labels = rows[index + 1].text.lowercased()
                        if labels.contains("withdrawals") && labels.contains("deposits") && labels.contains("balance") {
                            values = Layout.amounts(rows[index + 2].text)
                        }
                    }
                    if values.count == 3 { for (field, value) in zip([Total.debits, .credits, .closing], values) { totals[field, default: []].append(value) } }
                }
            }
        }
        return totals
    }

    private static func readTables(_ pages: [Page], period: Layout.Period, bank: String, account: String, orange: Bool = false) throws -> Statement {
        var totals = readTotals(pages)
        var transactions: [Transaction] = []
        var opening = totals[.opening]?.first
        var running = opening
        var tableFound = false
        var verified = 0
        var unchecked = 0
        var sectionCounts: [Int] = []

        var ongoingDate: String?
        for page in pages {
            var table: Table?
            var summaryTable: Table?
            var pending: Pending?
            var feeDate: String?
            var pageDebits: Int64 = 0
            var pageCredits: Int64 = 0

            func finish() throws {
                guard let row = pending, let table else { return }
                pending = nil
                if row.cells.isEmpty {
                    guard row.descriptions.isEmpty else { throw ImportError.missing("the transaction amount on page \(page.index)") }
                    return
                }
                guard let prior = running, !row.descriptions.isEmpty else { throw ImportError.missing("an opening balance or transaction description on page \(page.index)") }
                let balance = table.balance.flatMap { heading in
                    row.cells.last.flatMap { $0.word.right >= heading - 8 ? $0.cents : nil }
                }
                let amounts = (balance == nil ? row.cells : Array(row.cells.dropLast())).sorted { $0.word.right < $1.word.right }
                let debit: Int64, credit: Int64
                switch amounts.count {
                case 2:
                    guard let creditColumn = table.credit, amounts[0].word.right < max(table.debit, creditColumn) + 12 else {
                        throw ImportError.missing("the debit and credit column alignment on page \(page.index)")
                    }
                    let (left, right) = (abs(amounts[0].cents), abs(amounts[1].cents))
                    (debit, credit) = table.debit < creditColumn ? (left, right) : (right, left)
                case 1:
                    let amount = amounts[0]
                    if let creditColumn = table.credit {
                        let right = max(table.debit, creditColumn)
                        let isDebit: Bool
                        if amount.word.right < right - 6 { isDebit = table.debit < creditColumn }
                        else if amount.word.right > right + 12 { isDebit = table.debit > creditColumn }
                        else if let balance, unchecked == 0 { isDebit = balance < prior }
                        else { throw ImportError.missing("an unambiguous debit or credit on page \(page.index)") }
                        guard isDebit || amount.cents >= 0 else { throw ImportError.unreconciled }
                        (debit, credit) = isDebit ? (abs(amount.cents), 0) : (0, abs(amount.cents))
                    } else {
                        (debit, credit) = (max(-amount.cents, 0), max(amount.cents, 0))
                    }
                default: throw ImportError.missing("the transaction amounts on page \(page.index)")
                }
                let signed = credit - debit
                let after = prior + signed
                if let balance {
                    guard after == balance else { throw ImportError.mismatch("Running balance on page \(page.index)", after, balance) }
                    verified += 1
                    unchecked = 0
                } else {
                    unchecked += 1
                }
                running = after
                pageDebits += debit
                pageCredits += credit
                transactions.append(.init(date: row.date, description: row.descriptions.joined(separator: " "),
                                          cents: signed, balanceCents: after, sourcePage: page.index))
            }

            for line in page.lines {
                let text = line.text.lowercased()
                if let header = Table(line) {
                    try finish()
                    table = header; summaryTable = header; tableFound = true
                    continue
                }
                if bank == "HSBC", text.contains("transaction total"), let summaryTable {
                    try finish()
                    let values = summaryTable.money(line)
                    guard values.count == 2 else { throw ImportError.missing("both printed HSBC transaction totals on page \(page.index)") }
                    totals[.debits, default: []].append(abs(values[0].cents))
                    totals[.credits, default: []].append(abs(values[1].cents))
                    continue
                }
                if bank == "HSBC", let count = Layout.matches(#"^transaction number\s+(\d+)$"#, in: text).first,
                   let printed = Int(count.groups[1]) {
                    try finish()
                    sectionCounts.append(printed)
                    continue
                }
                guard let active = table else { continue }
                if text.contains("totals at end of page") {
                    try finish()
                    let expected = Layout.amounts(line.text)
                    if expected.count == 2, expected.map({ abs($0) }) != [pageDebits, pageCredits] { throw ImportError.unreconciled }
                    table = nil
                    continue
                }
                if ["account balance summary", "totals at end of period", "this statement includes", "your credit interest rate summary"]
                    .contains(where: text.contains) {
                    try finish()
                    table = nil
                    continue
                }

                var amounts = active.money(line)
                var description = active.descriptionText(line)
                if bank == "HSBC", let merged = line.words.last, amounts.count <= 1,
                   merged.left < active.debit, merged.right >= active.debit, text.contains("eftpos visa"),
                   let fields = Layout.matches(#"^(\d{8})(\d{1,5}\.\d{2})$"#, in: merged.text).first,
                   let amount = Layout.cents(fields.groups[2]) {
                    // Some HSBC text layers join the eight-digit EFTPOS
                    // reference directly to the debit. Printed totals still
                    // have to confirm the split before the import is accepted.
                    description += " " + fields.groups[1]
                    amounts = [(merged, amount)]
                }
                if text.contains("opening balance") || (text.contains("brought forward") && !text.contains("interest rate")) {
                    try finish()
                    guard let value = amounts.last?.cents else { throw ImportError.missing("the opening or brought-forward balance on page \(page.index)") }
                    if let running, running != value { throw ImportError.unreconciled }
                    if opening == nil { opening = value; totals[.opening, default: []].append(value) }
                    running = value
                    continue
                }
                if text.contains("closing balance") || text.contains("carried forward") {
                    try finish()
                    guard let value = amounts.last?.cents else { throw ImportError.missing("the closing or carried-forward balance on page \(page.index)") }
                    if let running, running != value { throw ImportError.unreconciled }
                    if text.contains("closing balance") { totals[.closing, default: []].append(value) }
                    table = nil
                    continue
                }
                if text.contains("transaction number") || text.contains("end of statement") || text.hasPrefix("important information") {
                    try finish()
                    table = nil
                    continue
                }
                let token = active.dateText(line)
                var day = try Layout.transactionDay(token, period: period)
                if bank == "BENDIGO" && text.contains("monthly transaction summary") {
                    try finish()
                    guard let date = day ?? ongoingDate else { throw ImportError.missing("the Bendigo fee date on page \(page.index)") }
                    feeDate = date
                    continue
                }
                if let date = feeDate {
                    if !text.contains("net transaction fees") {
                        if day != nil { throw ImportError.missing("the Bendigo fee summary on page \(page.index)") }
                        continue
                    }
                    guard amounts.count == 2 else { throw ImportError.missing("the Bendigo fee and balance on page \(page.index)") }
                    day = date
                    feeDate = nil
                }
                if let day {
                    try finish()
                    ongoingDate = day
                    pending = Pending(date: day, descriptions: [], cells: [], y: line.y)
                } else if !token.isEmpty {
                    continue
                } else if let first = amounts.first, let previous = pending?.cells.last,
                          active.balance == nil || first.word.right < (active.balance ?? 0) - 8 || previous.word.right >= (active.balance ?? 0) - 8 {
                    try finish()
                }
                if !amounts.isEmpty && pending == nil {
                    guard let ongoingDate else { throw ImportError.missing("the first transaction date on page \(page.index)") }
                    pending = Pending(date: ongoingDate, descriptions: [], cells: [], y: line.y)
                }
                if let current = pending, day != nil || !amounts.isEmpty || (!description.isEmpty && current.y - line.y <= 20
                    && line.words.filter({ $0.left >= active.date - 6 }).allSatisfy({
                        $0.left >= active.description - 4 && $0.right < active.amountStart + 4
                    })) {
                    if !description.isEmpty { pending?.descriptions.append(description) }
                    pending?.cells.append(contentsOf: amounts)
                    pending?.y = line.y
                }
            }
            try finish()
            guard feeDate == nil else { throw ImportError.missing("the net transaction fees on page \(page.index)") }
        }

        guard tableFound else { throw ImportError.missing("\(bank) transaction column headings") }
        guard let opening else { throw ImportError.missing("\(bank) opening balance") }
        guard let closing = totals[.closing]?.first else { throw ImportError.missing("\(bank) closing balance") }
        guard let running else { throw ImportError.missing("\(bank) running balance") }
        guard running == closing else { throw ImportError.mismatch("\(bank) closing balance", running, closing) }
        if !sectionCounts.isEmpty, sectionCounts.reduce(0, +) != transactions.count { throw ImportError.unreconciled }
        let debit = transactions.reduce(0) { $0 + max(-$1.cents, 0) }
        let credit = transactions.reduce(0) { $0 + max($1.cents, 0) }
        let expected: [Total: Int64] = [.opening: opening, .closing: closing, .debits: debit, .credits: credit]
        if orange && verified != transactions.count {
            throw ImportError.missing("a running balance for every ING Orange Everyday transaction")
        }
        if orange || (verified < transactions.count && bank != "ING") || bank == "HSBC" {
            guard totals[.debits]?.isEmpty == false, totals[.credits]?.isEmpty == false else { throw ImportError.missing("\(bank) printed debit and credit totals") }
        }
        for (key, values) in totals {
            let flow = key == .debits || key == .credits
            // HSBC's printed transaction totals belong to the whole account
            // period. A repeated identical total is checked once.
            if let target = expected[key],
               let printed = values.first(where: { (flow ? abs($0) : $0) != target }) {
                throw ImportError.mismatch("\(bank) \(key)", target, flow ? abs(printed) : printed)
            }
        }
        let identity = Layout.identity(bank, account)
        return Statement(accountID: identity.id, accountLabel: identity.label, start: period.start, end: period.end,
                         openingCents: opening, closingCents: closing, transactions: transactions)
    }

    private static func readGroupedUp(_ pages: [Page], period: Layout.Period, account: String) throws -> Statement {
        var totals = readTotals(pages)
        var saved: Int64?
        for page in pages {
            for (line, following) in zip(page.lines, page.lines.dropFirst()) {
                for field in [Total.opening, .closing] {
                    if let match = Layout.matches(field.pattern + #"\s*:?\s*("# + Layout.money + ")", in: line.text).first,
                       let value = Layout.cents(match.groups[1]) { totals[field, default: []].append(value) }
                }
                let labels = line.text.lowercased()
                if labels.contains("money in"), labels.contains("money out"), labels.contains("saved") {
                    let amounts = Layout.amounts(following.text)
                    if (3...4).contains(amounts.count) {
                        saved = amounts.last
                        totals[.credits, default: []].append(abs(amounts[amounts.count - 3]))
                        totals[.debits, default: []].append(abs(amounts[amounts.count - 2]))
                    }
                }
            }
        }
        guard saved == 0, Total.allCases.allSatisfy({ Set(totals[$0] ?? []).count == 1 }),
              let opening = totals[.opening]?.first, let closing = totals[.closing]?.first,
              let credits = totals[.credits]?.first, let debits = totals[.debits]?.first else { throw ImportError.missing("Up’s opening and closing balances, inflows, outflows and saver activity") }
        var transactions: [Transaction] = []
        var balance = opening
        for page in pages {
            var currentDay: String?
            var textParts: [String] = []
            var value: Int64?
            var pending = false
            func finish() throws {
                guard pending else { return }
                defer { pending = false; textParts = []; value = nil }
                guard let currentDay, let value, !textParts.isEmpty else { throw ImportError.missing("the Up payment date, amount or description") }
                balance += value
                transactions.append(.init(date: currentDay, description: textParts.joined(separator: " "),
                                          cents: value, balanceCents: balance, sourcePage: page.index))
            }
            for line in page.lines {
                var text = line.text
                if !Layout.matches(#"\b(?:saver transactions|statement was generated|page \d+ of|up banking terms)\b"#, in: text).isEmpty {
                    try finish()
                    currentDay = nil
                    continue
                }
                if let day = Layout.matches(#"^(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday),?\s+(.+)$"#, in: text).first {
                    try finish()
                    currentDay = try Layout.transactionDay(day.groups[1], period: period)
                    continue
                }
                if currentDay != nil, let clock = Layout.matches(#"\b\d{1,2}:\d{2}\s*(?:am|pm)\b"#, in: text).first {
                    try finish()
                    pending = true
                    text = (text as NSString).substring(from: clock.range.upperBound).trimmingCharacters(in: .whitespaces)
                }
                guard pending else { continue }
                if value == nil, let amount = Layout.matches("(" + Layout.money + #")\s*$"#, in: text).first,
                   amount.groups[1].contains("$"), let cents = Layout.cents(amount.groups[1]) {
                    let raw = amount.groups[1].trimmingCharacters(in: .whitespaces).uppercased()
                    value = raw.hasPrefix("+") || raw.hasSuffix("CR") ? abs(cents) : -abs(cents)
                    text = (text as NSString).substring(to: amount.range.location).trimmingCharacters(in: .whitespaces)
                }
                if !text.isEmpty { textParts.append(text) }
            }
            try finish()
        }
        guard balance == closing, credits == transactions.reduce(0, { $0 + max($1.cents, 0) }),
              debits == transactions.reduce(0, { $0 + max(-$1.cents, 0) }) else { throw ImportError.unreconciled }
        let identity = Layout.identity("UP", account)
        return Statement(accountID: identity.id, accountLabel: identity.label, start: period.start, end: period.end,
                         openingCents: opening, closingCents: closing, transactions: transactions)
    }
}
