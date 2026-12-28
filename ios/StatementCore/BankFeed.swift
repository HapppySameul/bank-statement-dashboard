import Foundation

struct BankFeed: Codable {
    var accounts: [Account]

    struct Account: Codable, Identifiable {
        let id, bank, name, currency, from, to: String
        let closingMinor: Int64?
        var transactions: [Row]
        var lastFour: String? = nil

        var issuer: String? {
            switch bank.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
            case "BOQ", "MYBOQ", "BANK OF QUEENSLAND", "BANK OF QUEENSLAND LIMITED": return "BOQ"
            case "CBA", "COMMBANK", "COMMONWEALTH BANK", "COMMONWEALTH BANK OF AUSTRALIA": return "CBA"
            case "ING", "ING AUSTRALIA", "ING BANK (AUSTRALIA) LIMITED": return "ING"
            case "HSBC", "HSBC AUSTRALIA", "HSBC BANK AUSTRALIA LIMITED": return "HSBC"
            default: return nil
            }
        }

        var identity: String? {
            guard let issuer, let lastFour, lastFour.utf8.count == 4,
                  lastFour.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return issuer + " ••" + lastFour
        }
    }

    func unique(_ account: Account) -> Bool {
        guard let identity = account.identity else { return false }
        return accounts.filter { $0.identity == identity }.map(\.id) == [account.id]
    }

    struct Row: Codable, Equatable {
        let id, date, description, status: String
        let amountMinor: Int64
    }

    // Deliberately narrow CSV dialect. A single account and explicit coverage per file.
    static func csv(_ text: String) throws -> Self {
        let lines = text.split(whereSeparator: \.isNewline)
        guard lines.first == "account,bank,lastFour,currency,from,to,closingMinor,id,date,description,status,amountMinor",
              lines.count > 1, !text.contains("\"") else { throw ImportError.incomplete }
        var header = [String]()
        var rows = [Row]()
        for line in lines.dropFirst() {
            let f = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 12, let cents = Int64(f[11]) else { throw ImportError.incomplete }
            if header.isEmpty { header = Array(f.prefix(7)) }
            guard f.starts(with: header) else { throw ImportError.incomplete }
            rows.append(Row(id: f[7], date: f[8], description: f[9], status: f[10], amountMinor: cents))
        }
        return Self(accounts: [Account(id: header[0], bank: header[1], name: "Bank account", currency: header[3],
            from: header[4], to: header[5], closingMinor: Int64(header[6]), transactions: rows, lastFour: header[2])])
    }
}

struct FeedLink: Codable {
    let accountID, bank, from, to: String
    let synced: Date
    let posted: [BankFeed.Row]
    var wroteStatement: Bool? = nil
}

extension Ledger {
    mutating func releaseUnusedLink(_ linkKey: String) throws {
        guard feedLinks?[linkKey]?.wroteStatement == false,
              !statements.contains(where: { $0.feedSource == linkKey }) else { throw ImportError.overlap }
        feedLinks?.removeValue(forKey: linkKey)
        if feedLinks?.isEmpty == true { feedLinks = nil }
    }

    func verifiedKey(for account: BankFeed.Account) -> String? {
        guard let identity = account.identity else { return nil }
        let keys = Set(statements.filter { $0.feedSource == nil && $0.accountLabel == identity }.map(\.accountID))
        guard keys.count == 1, let key = keys.first,
              statements.allSatisfy({ $0.accountID != key || $0.accountLabel == identity }) else { return nil }
        return key
    }

    // Only append to an explicitly matched, independently balanced statement.
    // Never rebuild historical rows, whose positions identify manual edits.
    mutating func accept(_ account: BankFeed.Account, matching key: String, source: String,
                         now: Date = Date()) throws -> Int {
        let linkKey = source + ":" + account.id
        let link = feedLinks?[linkKey]
        let history = statements.filter { $0.accountID == key }
        guard verifiedKey(for: account) == key, !account.id.isEmpty, !account.bank.isEmpty, !account.name.isEmpty,
              let last = history.max(by: { $0.end < $1.end }),
              link.map({ $0.accountID == key && $0.bank == account.bank }) ?? true,
              !(feedLinks ?? [:]).contains(where: {
                  $0.key.hasPrefix(source + ":") && $0.key != linkKey && $0.value.accountID == key
              }) else { throw ImportError.missingAccount }
        guard account.currency == "AUD" else { throw ImportError.unsupportedCurrency }
        let format = StatementDate.formatter("yyyy-MM-dd")
        format.timeZone = TimeZone(identifier: "Australia/Sydney")
        func valid(_ value: String) -> Bool {
            guard value.count == 10, let date = format.date(from: value) else { return false }
            return format.string(from: date) == value
        }
        guard valid(account.from), valid(account.to), account.from <= account.to,
              account.to <= format.string(from: now), account.to >= last.end,
              let next = StatementDate.nextDay(last.end), account.from <= next,
              let closing = account.closingMinor, account.transactions.count <= 100_000
        else { throw ImportError.incomplete }

        // A rolling feed can start well before the first imported PDF.
        // Compare only the contiguous local suffix. Earlier history stays untouched.
        var start = last.start
        for section in history.sorted(by: { $0.end > $1.end }) where section.end < last.end {
            guard section.end >= start || StatementDate.nextDay(section.end) == start else { break }
            start = min(start, section.start)
        }
        let covered = max(account.from, start)
        var seen = Set<String>()
        var posted = [BankFeed.Row]()
        for row in account.transactions {
            if row.status == "PENDING" { continue }
            guard row.status == "POSTED", !row.id.isEmpty, seen.insert(row.id).inserted,
                  valid(row.date), row.date >= account.from, row.date <= account.to,
                  !row.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  row.amountMinor.magnitude <= 10_000_000_000_000 else { throw ImportError.incomplete }
            if row.date >= covered { posted.append(row) }
        }
        let previous = link?.posted ?? []
        let byID = Dictionary(uniqueKeysWithValues: posted.map { ($0.id, $0) })
        for row in previous where row.date >= covered || seen.contains(row.id) {
            guard byID[row.id] == row else { throw ImportError.overlap }
        }

        // An overlap must agree in both directions. Repeated amounts with
        // indistinguishable descriptions in a PDF require human review.
        let extend = link?.to == last.end && last.feedSource == linkKey
        let priorIDs = Set(previous.map(\.id))
        func newRow(_ row: BankFeed.Row) -> Bool {
            row.date > last.end || (extend && row.date == last.end && !priorIDs.contains(row.id))
        }
        let shared = history.flatMap(\.transactions).filter { $0.date >= covered }
        let incoming = posted.filter { !newRow($0) }
        struct Match: Hashable {
            let day: String
            let cents: Int64
            let memo: String
        }
        let saved = shared.map { Match(day: $0.date, cents: $0.cents, memo: $0.description) }
        let offered = incoming.map { Match(day: $0.date, cents: $0.amountMinor, memo: $0.description) }
        let counts = Dictionary(grouping: saved, by: { $0 }).mapValues(\.count)
        guard counts == Dictionary(grouping: offered, by: { $0 }).mapValues(\.count),
              Set(saved).count == saved.count || incoming.allSatisfy({ priorIDs.contains($0.id) }) else { throw ImportError.overlap }

        let fresh = posted.filter(newRow).sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        var balance = last.closingCents
        var rows = [Transaction]()
        for row in fresh {
            let (sum, overflow) = balance.addingReportingOverflow(row.amountMinor)
            guard !overflow else { throw ImportError.unreconciled }
            balance = sum
            rows.append(Transaction(date: row.date, description: row.description,
                                    cents: row.amountMinor, balanceCents: balance, sourcePage: 0))
        }
        guard closing == balance else { throw ImportError.unreconciled }
        let writing = account.to > last.end || !rows.isEmpty
        if writing {
            let continuePeriod = extend && fresh.first?.date == last.end
            let statement = Statement(accountID: key, accountLabel: last.accountLabel,
                start: continuePeriod ? last.start : next, end: account.to,
                openingCents: continuePeriod ? last.openingCents : last.closingCents,
                closingCents: closing, transactions: (continuePeriod ? last.transactions : []) + rows,
                feedSource: linkKey)
            try appendFeed(statement, replacing: continuePeriod ? last : nil)
        }
        if feedLinks == nil { feedLinks = [:] }
        feedLinks?[linkKey] = FeedLink(accountID: key, bank: account.bank, from: covered,
            to: account.to, synced: now, posted: previous.filter { $0.date < covered } + posted,
            wroteStatement: writing || (link != nil && link?.wroteStatement != false))
        return fresh.count
    }
}
