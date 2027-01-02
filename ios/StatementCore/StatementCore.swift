import Foundation

struct Transaction: Codable, Equatable, Sendable {
    let date: String
    var description: String
    let cents: Int64
    let balanceCents: Int64
    var sourcePage: Int? = nil

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.date == rhs.date && lhs.description == rhs.description && lhs.cents == rhs.cents
            && lhs.balanceCents == rhs.balanceCents
    }
}

struct Statement: Codable, Equatable, Identifiable, Sendable {
    let accountID: String
    let accountLabel: String
    let start: String
    let end: String
    let openingCents: Int64
    let closingCents: Int64
    let transactions: [Transaction]

    var id: String { "\(accountID)/\(start)/\(end)" }
}

enum ImportError: LocalizedError {
    case unreadable, locked, wrongPassword, tooLarge, unsupported, missingAccount, incomplete, unreconciled, overlap
    case noText(Int), missing(String), mismatch(String, Int64, Int64), unsupportedCurrency, invalidPages(Int)
    case fileAccess, saveFailed

    var errorDescription: String? {
        switch self {
        case .unreadable: "This PDF is damaged or unreadable. Download the original again."
        case .fileAccess: "Files could not provide this PDF. Download it locally and select it again."
        case .saveFailed: "Could not save this import. Check available space and retry."
        case .noText(let page): "Page \(page) has no usable text. Check the scan or choose the original searchable PDF."
        case .wrongPassword: "This password did not unlock the PDF. Check the statement password and retry."
        case .missing(let field): "Could not read \(field). Check that you selected the complete statement."
        case .invalidPages(let page): "Printed page numbers disagree at PDF page \(page). Select the complete statement."
        case .mismatch(let check, let actual, let expected):
            "\(check) failed. Calculated \(Decimal(actual) / 100), printed \(Decimal(expected) / 100). Check the source statement."
        case .unsupportedCurrency: "This currency layout needs review. Choose an AUD bank statement or a supported brokerage export."
        case .locked: "This PDF needs its statement password."
        case .tooLarge: "Choose a statement up to 20 MB and 240 pages."
        case .unsupported: "This statement layout or currency is unsupported. Choose a supported original PDF export."
        case .missingAccount: "The statement needs an identifiable account number."
        case .incomplete: "The transaction table is incomplete. Check for missing pages or clipped columns."
        case .unreconciled: "The statement figures do not match its printed balances or totals."
        case .overlap: "This period overlaps an existing statement for this account. Choose a non-overlapping statement."
        }
    }
}

struct Ledger: Codable, Sendable {
    enum ImportResult: Equatable { case added, duplicate }

    private(set) var statements: [Statement] = []

    private var investments: [BrokerageStatement]?
    private var importedPDFs: Set<String>?
    private var bankSources: [String: Set<String>]?
    private var corrections: [String: String]?

    func editPrefix(for statement: Statement) -> String {
        corrections?[statement.accountID + "/" + statement.start] ?? ""
    }

    mutating func removeBankPeriod(_ target: Statement) throws {
        guard statements.filter({ $0.accountLabel == target.accountLabel && $0.start == target.start && $0.end == target.end }).count == 1,
              let i = statements.firstIndex(of: target),
              statements.filter({ $0.id == target.id }).count == 1 else { throw ImportError.overlap }
        statements.remove(at: i)
        interimClosings?.removeAll {
            $0.id == target.accountID && $0.date > target.start && $0.date <= target.end
        }
        // A replacement can reuse dates and row indexes with entirely different merchants.
        if corrections == nil { corrections = [:] }
        corrections?[target.accountID + "/" + target.start] = UUID().uuidString + "/"
        for (digest, ids) in bankSources ?? [:] where ids.contains(target.id) {
            importedPDFs?.remove(digest)
            bankSources?[digest] = nil
        }
    }

    func validatedRecovery() throws {
        var rebuilt = Ledger()
        for s in statements {
            guard !s.accountID.isEmpty, StatementDate.nextDay(s.start) != nil,
                  StatementDate.nextDay(s.end) != nil, s.scanReconciled,
                  try rebuilt.add(s) == .added else { throw ImportError.unreadable }
        }
        guard rebuilt.statements.count == statements.count else { throw ImportError.overlap }
        for broker in brokerageStatements {
            guard !broker.checks.isEmpty, try rebuilt.add(.brokerage(broker)) == 1 else {
                throw ImportError.unreadable
            }
        }
    }

    struct CashSnapshot: Codable, Sendable, Equatable {
        let id: String
        let name: String
        let date: String
        let cents: Int64

        init(_ statement: Statement) {
            id = statement.accountID
            name = statement.accountLabel
            date = statement.end
            cents = statement.closingCents
        }
    }

    private var interimClosings: [CashSnapshot]?
    var cashSnapshots: [CashSnapshot] { statements.map(CashSnapshot.init) + (interimClosings ?? []) }

    private mutating func keepClosing(_ statement: Statement) {
        let snapshot = CashSnapshot(statement)
        if !cashSnapshots.contains(snapshot) { interimClosings = (interimClosings ?? []) + [snapshot] }
    }


    func hasImported(_ fingerprint: String) -> Bool { importedPDFs?.contains(fingerprint) == true }

    mutating func importVerified(_ document: ImportedStatement, fingerprint: String) throws -> Int {
        if hasImported(fingerprint) { return 0 }
        if case .brokerage(let broker) = document, !brokerageStatements.contains(broker) {
            try broker.validateImport(against: self)
        }
        let count = try add(document)
        if importedPDFs == nil { importedPDFs = [] }
        importedPDFs?.insert(fingerprint)
        if case .bank(let sections) = document {
            if bankSources == nil { bankSources = [:] }
            bankSources?[fingerprint] = Set(sections.map(\.id))
        }
        return count
    }
    private(set) var usdToAUDByDate: [String: Decimal]?

    mutating func setUSDRates(_ rates: [String: Decimal]) {
        let closingDates = Set(brokerageStatements.filter { $0.currency == "USD" }.map(\.end))
        usdToAUDByDate = rates.filter { closingDates.contains($0.key) && $0.value > 0 }
    }

    var brokerageStatements: [BrokerageStatement] { investments ?? [] }

    mutating func add(_ document: ImportedStatement) throws -> Int {
        switch document {
        case .bank(let sections):
            var candidate = self
            var added = 0
            for statement in sections where try candidate.add(statement) == .added { added += 1 }
            self = candidate
            return added
        case .brokerage(let statement):
            if brokerageStatements.contains(statement) { return 0 }
            guard !brokerageStatements.contains(where: {
                $0.accountID == statement.accountID && $0.start == statement.start && $0.end == statement.end
            }) else { throw ImportError.overlap }
            investments = brokerageStatements + [statement]
            return 1
        }
    }

    mutating func add(_ statement: Statement) throws -> ImportResult {
        // An interim download can be a strict prefix of a longer export.
        // Require identical rows on every shared day and the same cut-off balance.
        func covers(_ longer: Statement, _ shorter: Statement) -> Bool {
            guard longer.accountID == shorter.accountID, longer.start == shorter.start, longer.end >= shorter.end,
                  longer.openingCents == shorter.openingCents else { return false }
            let prefix = longer.transactions.filter { $0.date <= shorter.end }
            return prefix == shorter.transactions && (prefix.last?.balanceCents ?? longer.openingCents) == shorter.closingCents
        }
        if statements.contains(where: { covers($0, statement) }) {
            keepClosing(statement)
            return .duplicate
        }
        let retained = statements.filter { !covers(statement, $0) }
        guard !retained.contains(where: { existing in
            guard existing.accountID == statement.accountID,
                  existing.start <= statement.end, statement.start <= existing.end else { return false }
            let (earlier, later) = existing.start <= statement.start ? (existing, statement) : (statement, existing)
            let boundary = earlier.end
            let sharedBoundary = earlier.start < later.start && boundary == later.start && later.start < later.end
            let balancesAgree = earlier.closingCents == later.openingCents
            let earlierHasRows = earlier.transactions.contains { $0.date == boundary }
            let laterHasRows = later.transactions.contains { $0.date == boundary }
            return !(sharedBoundary && balancesAgree && !(earlierHasRows && laterHasRows))
        }) else { throw ImportError.overlap }
        let replaced = statements.filter { covers(statement, $0) }
        statements = retained + [statement]
        for earlier in replaced { keepClosing(earlier) }
        return .added
    }

    var accountCount: Int { Set(statements.map(\.accountID)).count }

    var months: [String] {
        var result = Set<String>()
        for statement in statements {
            var month = String(statement.start.prefix(7))
            let endMonth = String(statement.end.prefix(7))
            while month <= endMonth {
                result.insert(month)
                guard let next = StatementDate.nextMonth(month), next > month else { break }
                month = next
            }
        }
        return result.sorted(by: >)
    }

    func review(month: String) -> MonthlyReview {
        let entries = statements.flatMap { statement in
            statement.transactions.enumerated().compactMap { index, row -> MonthlyReview.Entry? in
                guard row.date.hasPrefix(month + "-") else { return nil }
                return .init(id: "\(statement.id)/\(index)", account: statement.accountLabel, transaction: row)
            }
        }.sorted { lhs, rhs in
            if lhs.transaction.date == rhs.transaction.date { return lhs.id < rhs.id }
            return lhs.transaction.date > rhs.transaction.date
        }
        let incompleteAccounts = Dictionary(grouping: statements, by: \.accountID).values.filter { account in
            guard let next = StatementDate.nextMonth(month) else { return true }
            var needed = month + "-01"
            for statement in account.sorted(by: { $0.start < $1.start }) where statement.scanReconciled {
                if statement.end < needed { continue }
                if statement.start > needed { break }
                guard let after = StatementDate.nextDay(statement.end) else { return true }
                needed = after
                if needed >= next + "-01" { return false }
            }
            return true
        }.compactMap { $0.first?.accountLabel }.sorted()
        return MonthlyReview(transactions: entries, incompleteAccounts: incompleteAccounts)
    }
}

struct MonthlyReview {
    struct Entry: Identifiable {
        let id: String
        let account: String
        let transaction: Transaction
    }

    let transactions: [Entry]
    let incompleteAccounts: [String]

    var debitCents: Int64 { transactions.reduce(0) { $0 + max(0, -$1.transaction.cents) } }
    var creditCents: Int64 { transactions.reduce(0) { $0 + max(0, $1.transaction.cents) } }
}

enum StatementDate {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_AU_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter
    }

    static func nextDay(_ day: String) -> String? {
        let dates = formatter("yyyy-MM-dd")
        guard let date = dates.date(from: day),
              let next = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
        return dates.string(from: next)
    }

    static func nextMonth(_ month: String) -> String? {
        guard let date = formatter("yyyy-MM-dd").date(from: month + "-01"),
              let next = calendar.date(byAdding: .month, value: 1, to: date) else { return nil }
        return formatter("yyyy-MM").string(from: next)
    }
}

extension Ledger {
    // Recovery only adds absent bank periods. Never supersede an existing export.
    mutating func recoverBanks(from backup: Ledger) throws -> Int {
        try backup.validatedRecovery()
        var candidate = self
        for s in backup.statements where !statements.contains(s) {
            guard !statements.contains(where: { $0.accountID == s.accountID && $0.start == s.start }),
                  try candidate.add(s) == .added else { throw ImportError.overlap }
            for snapshot in backup.interimClosings ?? [] where snapshot.id == s.accountID &&
                snapshot.date > s.start && snapshot.date <= s.end && !candidate.cashSnapshots.contains(snapshot) {
                if candidate.interimClosings == nil { candidate.interimClosings = [] }
                candidate.interimClosings?.append(snapshot)
            }
            let key = s.accountID + "/" + s.start
            if candidate.corrections == nil { candidate.corrections = [:] }
            candidate.corrections?[key] = backup.corrections?[key]
        }
        let count = candidate.statements.count - statements.count
        guard count > 0, statements.allSatisfy(candidate.statements.contains) else { throw ImportError.overlap }
        self = candidate
        return count
    }
}

extension StatementDate {
    static func validDay(_ text: String) -> Bool {
        let format = formatter("yyyy-MM-dd")
        guard text.utf8.count == 10, let date = format.date(from: text) else { return false }
        return format.string(from: date) == text
    }
}

extension Ledger {
    var isPristine: Bool {
        statements.isEmpty && brokerageStatements.isEmpty && (corrections ?? [:]).isEmpty &&
        (importedPDFs ?? []).isEmpty && (bankSources ?? [:]).isEmpty &&
        (interimClosings ?? []).isEmpty && (usdToAUDByDate ?? [:]).isEmpty
    }

    func validatePortable() throws {
        try validatedRecovery()
        let format = StatementDate.formatter("yyyy-MM-dd")
        var dates = Set<String>()
        func valid(_ day: String) -> Bool {
            if dates.contains(day) { return true }
            guard day.utf8.count == 10, let date = format.date(from: day), format.string(from: date) == day else { return false }
            dates.insert(day)
            return true
        }
        var magnitude = Decimal.zero
        for s in statements {
            guard valid(s.start), valid(s.end), !s.accountLabel.isEmpty else { throw RecoveryFailure.invalid }
            magnitude += abs(Decimal(s.openingCents)) + abs(Decimal(s.closingCents))
            var running = Decimal(s.openingCents)
            for t in s.transactions {
                running += Decimal(t.cents)
                guard valid(t.date), !t.description.isEmpty, running == Decimal(t.balanceCents)
                else { throw RecoveryFailure.invalid }
                magnitude += abs(Decimal(t.cents)) + abs(Decimal(t.balanceCents))
            }
        }
        for close in interimClosings ?? [] {
            guard valid(close.date), statements.contains(where: { s in
                s.accountID == close.id && s.start <= close.date && close.date <= s.end &&
                (s.transactions.last(where: { $0.date <= close.date })?.balanceCents ?? s.openingCents) == close.cents
            }) else { throw RecoveryFailure.invalid }
        }
        var checked = Ledger()
        for broker in brokerageStatements {
            try broker.validateImport(against: checked)
            guard valid(broker.start), !broker.accountLabel.isEmpty, ["AUD", "USD"].contains(broker.currency)
            else { throw RecoveryFailure.invalid }
            magnitude += abs(Decimal(broker.openingCents)) + abs(Decimal(broker.closingCents)) + abs(Decimal(broker.cashCents))
            var value = Decimal(broker.cashCents)
            for item in broker.holdings {
                guard !item.symbol.isEmpty, item.price.map({ $0 >= 0 &&
                    abs($0 * item.quantity * 100 - Decimal(item.marketValueCents)) <= 1 }) ?? true
                else { throw RecoveryFailure.invalid }
                value += Decimal(item.marketValueCents)
                magnitude += abs(Decimal(item.marketValueCents))
            }
            // PDFs retain only one set of positions. Betashares can close on net
            // rather than gross value, and IBKR NAV can include other accruals.
            switch broker.checks {
            case BrokerageStatement.csvChecks:
                guard value == Decimal(broker.closingCents), broker.start == broker.end,
                      !broker.holdings.isEmpty, broker.holdings.allSatisfy({ $0.price != nil && $0.exchange != nil })
                else { throw RecoveryFailure.invalid }
            case BrokerageStatement.betaChecks where broker.currency == "AUD",
                 BrokerageStatement.ibkrChecks where broker.currency == "USD": break
            default: throw RecoveryFailure.invalid
            }
            _ = try checked.add(.brokerage(broker))
        }
        guard magnitude < Decimal(Int64.max),
              (importedPDFs ?? []).allSatisfy({ $0.utf8.count == 64 && $0.allSatisfy(\.isHexDigit) }),
              (bankSources ?? [:]).keys.allSatisfy(hasImported) else { throw RecoveryFailure.invalid }
    }
}
