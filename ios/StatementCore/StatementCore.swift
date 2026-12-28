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
    var feedSource: String? = nil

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
            "\(check) failed. Calculated \(Decimal(actual) / 100), printed \(Decimal(expected) / 100). Check the source PDF."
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
    mutating func appendFeed(_ statement: Statement, replacing old: Statement?) throws {
        if let old, let index = statements.firstIndex(of: old) {
            guard old.feedSource != nil, old.feedSource == statement.feedSource,
                  old.accountID == statement.accountID, old.start == statement.start,
                  old.end <= statement.end, statement.transactions.starts(with: old.transactions)
            else { throw ImportError.overlap }
            if old.end < statement.end { statements[index] = statement; keepClosing(old) }
            else { statements[index] = statement }
        } else {
            _ = try add(statement)
        }
    }

    var feedLinks: [String: FeedLink]?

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
        let count = try add(document)
        if importedPDFs == nil { importedPDFs = [] }
        importedPDFs?.insert(fingerprint)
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
            for statement in account.sorted(by: { $0.start < $1.start }) {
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
