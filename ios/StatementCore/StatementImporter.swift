import CryptoKit
import Foundation
import PDFKit

enum ImportedStatement: Sendable {
    case bank([Statement])
    case brokerage(BrokerageStatement)
}

enum StatementImporter {
    static let maxBytes = 20 * 1024 * 1024

    static func read(_ data: Data) throws -> Statement {
        guard case .bank(let statements) = try readDocument(data), statements.count == 1 else {
            throw ImportError.unsupported
        }
        return statements[0]
    }

    static func readDocument(_ data: Data, password: String? = nil) throws -> ImportedStatement {
        try inspect(data, passwords: password.map { [$0] } ?? []).statement
    }

    struct Reading: Sendable {
        let statement: ImportedStatement
        let scannedPages: [Int]
        let passwordUsed: Int?
        let accountCheck: SemanticStatement.AccountCheck?
    }

    static func inspect(_ data: Data, passwords: [String], correctingPassword: Bool = false,
                        savedPasswords: () throws -> [String] = { [] }) throws -> Reading {
        guard data.count <= maxBytes else { throw ImportError.tooLarge }
        guard let document = PDFDocument(data: data) else { throw ImportError.unreadable }
        var matched: Int?
        if document.isLocked {
            let candidates = try passwords.isEmpty ? savedPasswords() : passwords
            for (index, candidate) in candidates.enumerated() where !candidate.isEmpty {
                if document.unlock(withPassword: candidate), !document.isLocked {
                    matched = index
                    break
                }
            }
            guard matched != nil else { throw correctingPassword ? ImportError.wrongPassword : ImportError.locked }
        }
        guard document.pageCount > 0 else { throw ImportError.unreadable }
        guard document.pageCount <= 240 else { throw ImportError.tooLarge }
        let layout = try PDFStatementLayout(document)
        let known: ImportedStatement?
        let failure: ImportError
        do {
            known = try parseKnown(layout)
            failure = .unsupported
        } catch let error as ImportError {
            switch error {
            case .unsupported, .missing:
                known = nil
                failure = error
            default: throw error
            }
        }
        // A known table can share these headings but ignore the explicit row count.
        // Require both interpretations to agree when both recognise this format.
        if let (statement, check) = try SemanticStatement.read(layout) {
            if let known {
                guard case .bank(let sections) = known, sections == [statement] else { throw ImportError.unreconciled }
            }
            return Reading(statement: .bank([statement]), scannedPages: layout.scannedPages,
                           passwordUsed: matched, accountCheck: check)
        }
        guard let known else {
            if case .unsupported = failure, let page = layout.scannedPages.first {
                throw ImportError.missing("a supported issuer and table layout in the scan on page \(page)")
            }
            throw failure
        }
        return Reading(statement: known, scannedPages: layout.scannedPages, passwordUsed: matched, accountCheck: nil)
    }

    private static func parseKnown(_ layout: PDFStatementLayout) throws -> ImportedStatement {
        let extracted = layout.rawPages[0]
        let header = extracted.lowercased()
        if header.contains("betashares direct") && header.contains("statement") {
            return .brokerage(try BrokerageStatementReader.readBetashares(layout))
        }
        if header.contains("interactive brokers") || header.contains("mtm summary") {
            return .brokerage(try BrokerageStatementReader.readIBKR(layout))
        }
        // BOQ also appears in the legal footer of other brands.
        let retail = RetailBankProfiles.detect(extracted)
        if header.contains("bank of queensland limited"), retail == nil {
            return .bank([try readBOQ(layout, summary: extracted)])
        }
        let bank: String
        if header.contains("hsbc bank australia") ||
            (header.contains("statement period from") && header.contains("debits/withdrawals")) {
            bank = "HSBC"
        } else if header.contains("ing is a business name") || header.contains("ing bank (australia)") ||
                    header.contains("ing orange everyday") ||
                    (header.contains("orange everyday number") && header.contains("account name: orange everyday")) {
            bank = "ING"
        } else if let retail {
            bank = retail
        } else {
            throw ImportError.unsupported
        }
        return .bank(try RetailStatementReader.read(layout, bank: bank))
    }

    private static func readBOQ(_ layout: PDFStatementLayout, summary: String) throws -> Statement {

        let period = captures(#"(\d{1,2}\s+[A-Za-z]{3}\s+\d{4})\s*[-–]\s*(\d{1,2}\s+[A-Za-z]{3}\s+\d{4})"#, in: summary)
        let printedDate = StatementDate.formatter("d MMM yyyy")
        let isoDate = StatementDate.formatter("yyyy-MM-dd")
        guard period.count == 2, let startDate = printedDate.date(from: period[0]),
              let endDate = printedDate.date(from: period[1]), startDate <= endDate,
              endDate.timeIntervalSince(startDate) < 367 * 86_400 else { throw ImportError.missing("BOQ’s statement period") }
        let start = isoDate.string(from: startDate)
        let end = isoDate.string(from: endDate)

        try layout.verifyPageNumbers()
        let cover = layout.pages[0].map(\.text).joined(separator: "\n")
        let amount = #"\$\s*(-?[\d,]+\.\d{2})"#
        let labels = ["Opening balance", "Total credits", "Total debits", "Closing balance"]
        let columns = labels.compactMap { captures($0 + #"\s+"# + amount, in: cover).first }
        let stacked = captures("Closing balance\\s+" + Array(repeating: amount, count: 4).joined(separator: "\\s+"), in: summary)
        let totals = columns.count == 4 ? columns : stacked
        guard totals.count == 4, let opening = cents(totals[0]), let printedCredits = cents(totals[1]),
              let printedDebits = cents(totals[2]), let closing = cents(totals[3]),
              printedCredits >= 0 else { throw ImportError.missing("BOQ’s four account summary amounts on page 1") }
        let number = try layout.accountNumber(for: "BOQ")
        let accountID = SHA256.hash(data: Data("BOQ:\(number)".utf8)).map { String(format: "%02x", $0) }.joined()
        let accountLabel = "BOQ ••" + number.suffix(4)

        var transactions: [Transaction] = []
        var running = opening
        var credits: Int64 = 0
        var debits: Int64 = 0
        guard let startYear = Int(start.prefix(4)), let endYear = Int(end.prefix(4)) else {
            throw ImportError.missing("the year of the BOQ statement")
        }
        let years = startYear...endYear
        let shortDate = StatementDate.formatter("d-MMM yyyy")
        let datePattern = #"^\d{1,2}-[A-Za-z]{3}$"#

        for (index, page) in layout.pages.enumerated() {
            var previousY: CGFloat?
            for row in page {
                let day = row.text(from: 40, to: 95)
                let detail = row.text(from: 170, to: 280)
                if day.range(of: datePattern, options: .regularExpression) != nil {
                    let dates = years.compactMap { shortDate.date(from: "\(day) \($0)") }
                        .filter { $0 >= startDate && $0 <= endDate }
                    let debit = columnAmount(row.text(from: 280, to: 360))
                    let credit = columnAmount(row.text(from: 360, to: 470))
                    guard dates.count == 1 else { throw ImportError.missing("a BOQ transaction date on page \(index + 1)") }
                    guard !detail.isEmpty, (debit != 0) != (credit != 0) else {
                        throw ImportError.missing("the BOQ description or debit/credit on page \(index + 1)")
                    }
                    debits += abs(debit)
                    credits += abs(credit)
                    let signed = abs(credit) - abs(debit)
                    running += signed
                    let balance = row.text(from: 470, to: 580)
                    guard let printed = balance.isEmpty && running == 0 ? 0 : cents(balance) else {
                        throw ImportError.missing("a running balance on page \(index + 1)")
                    }
                    guard printed == running else {
                        throw ImportError.mismatch("BOQ running balance on page \(index + 1)", running, printed)
                    }
                    transactions.append(.init(date: isoDate.string(from: dates[0]), description: detail,
                        cents: signed, balanceCents: running, sourcePage: index + 1))
                    previousY = row.y
                } else if let y = previousY, y - row.y <= 16, !detail.isEmpty, row.text == detail {
                    transactions[transactions.count - 1].description += " " + detail
                    previousY = row.y
                } else { previousY = nil }
            }
        }

        guard debits == abs(printedDebits) else { throw ImportError.mismatch("BOQ debits", debits, abs(printedDebits)) }
        guard credits == printedCredits else { throw ImportError.mismatch("BOQ credits", credits, printedCredits) }
        guard running == closing else { throw ImportError.mismatch("BOQ closing balance", running, closing) }
        return Statement(accountID: accountID, accountLabel: accountLabel, start: start, end: end,
                         openingCents: opening, closingCents: closing, transactions: transactions)
    }

    private static func columnAmount(_ column: String) -> Int64 {
        // A long description can cross a column boundary. Only a complete
        // amount at the end of the cell can be a debit or credit.
        guard let value = captures(#"(?:^|\s)(-?\s*\$?\s*[\d,]+\.\d{2})$"#, in: column).first else { return 0 }
        return cents(value) ?? 0
    }

    private static func cents(_ text: String) -> Int64? {
        let cleaned = text.replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: ",", with: "").filter { !$0.isWhitespace }
        guard cleaned.range(of: #"^-?\d{1,11}\.\d{2}$"#, options: .regularExpression) != nil else { return nil }
        return Int64(cleaned.replacingOccurrences(of: ".", with: ""))
    }

    private static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return [] }
        return (1..<match.numberOfRanges).compactMap {
            Range(match.range(at: $0), in: text).map { String(text[$0]) }
        }
    }

}

extension Statement {
    var scanCredits: Decimal { transactions.reduce(Decimal.zero) { $0 + max(0, Decimal($1.cents)) } }
    var scanDebits: Decimal { transactions.reduce(Decimal.zero) { $0 - min(0, Decimal($1.cents)) } }
    var scanReconciled: Bool {
        Decimal(openingCents) + scanCredits - scanDebits == Decimal(closingCents) &&
        start <= end && transactions.allSatisfy { start <= $0.date && $0.date <= end }
    }
}

extension ImportedStatement {
    var readyForScanApproval: Bool {
        switch self {
        case .bank(let sections): !sections.isEmpty && sections.allSatisfy(\.scanReconciled)
        case .brokerage(let broker): !broker.checks.isEmpty
        }
    }
}
