import CryptoKit
import Foundation
import PDFKit

struct PDFStatementLayout {
    struct Word {
        let text: String
        let left: CGFloat
        let right: CGFloat
        let y: CGFloat
    }

    struct Line {
        let words: [Word]
        var text: String { words.map(\.text).joined(separator: " ") }
        var y: CGFloat { words[0].y }

        func text(from start: CGFloat, to end: CGFloat) -> String {
            words.filter { $0.left >= start && $0.left < end }.map(\.text).joined(separator: " ")
        }
    }

    let pages: [[Line]]
    let rawPages: [String]
    let scannedPages: [Int]

    init(_ document: PDFDocument) throws {
        var scans: [Int] = []
        var extracted: [[Line]] = []
        var raw: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { throw ImportError.missing("PDF page \(index + 1)") }
            let glyphCount = page.numberOfCharacters
            guard glyphCount <= 50_000 else { throw ImportError.tooLarge }
            let layer = page.string ?? ""
            if layer.filter({ $0.isLetter || $0.isNumber }).count < 8 {
                // Some ANZ exports include a blank duplex back sheet. Only
                // skip an empty, trailing page with no PDF content stream.
                if index > 0, index == document.pageCount - 1, layer.isEmpty,
                   let dictionary = page.pageRef?.dictionary, !CGPDFDictionaryGetObject(dictionary, "Contents", nil) {
                    raw.append("")
                    extracted.append([])
                    continue
                }
                let results = try autoreleasepool { try ScannedStatement.lines(page, number: index + 1) }
                scans.append(index + 1)
                extracted.append(results)
                raw.append(results.map(\.text).joined(separator: "\n"))
                continue
            }
            raw.append(layer)
            let box = page.bounds(for: .mediaBox)
            let lineBoxes = (page.selection(for: box)?.selectionsByLine() ?? [])
                .map { $0.bounds(for: page) }.filter { !$0.isEmpty }.sorted { $0.midY > $1.midY }
            if page.rotation == 90 {
                // A landscape IBKR export stores rotated text. PDFKit returns
                // selection bounds in page space but character bounds in a
                // different coordinate system for this layout.
                let selections = page.selection(for: box)?.selectionsByLine() ?? []
                var rows: [[Word]] = []
                for part in selections.sorted(by: { $0.bounds(for: page).midX < $1.bounds(for: page).midX }) {
                    let area = part.bounds(for: page)
                    let y = box.maxX - area.midX
                    let tokens = (part.string ?? "").split(whereSeparator: \.isWhitespace)
                    guard !tokens.isEmpty else { continue }
                    let step = area.height / CGFloat(tokens.joined(separator: " ").count)
                    var x = area.minY - box.minY
                    let words = tokens.map { token in
                        let right = x + CGFloat(token.count) * step
                        defer { x = right + step }
                        return Word(text: String(token), left: x, right: right, y: y)
                    }
                    if let last = rows.last?.first, abs(last.y - y) <= 2 {
                        rows[rows.count - 1].append(contentsOf: words)
                    } else { rows.append(words) }
                }
                extracted.append(rows.map { Line(words: $0.sorted { $0.left < $1.left }) })
                continue
            }
            // A vertical margin caption can span many transactions. Its
            // midpoint must not attract the digits of a neighbouring row.
            var bands: [CGRect] = []
            for line in lineBoxes where line.height <= 40 || line.width >= line.height {
                if let last = bands.last, last.midY - line.midY <= 3.5 {
                    bands[bands.count - 1] = last.union(line)
                } else {
                    bands.append(line)
                }
            }

            // PDFKit can insert blanks across columns and reorder its text
            // string. Build columns from the spatial glyphs on each line.
            var glyphRows = [[CGRect]](repeating: [], count: bands.count)
            for index in 0..<glyphCount {
                let glyph = page.characterBounds(at: index)
                guard !glyph.isEmpty, glyph.width < 18 else { continue }
                var low = 0
                var high = bands.count
                while low < high {
                    let middle = (low + high) / 2
                    if bands[middle].midY > glyph.midY { low = middle + 1 } else { high = middle }
                }
                let nearest = max(0, low - 1)..<min(low + 1, bands.count)
                if let row = nearest.min(by: {
                    abs(bands[$0].midY - glyph.midY) < abs(bands[$1].midY - glyph.midY)
                }), abs(bands[row].midY - glyph.midY) <= 4 {
                    glyphRows[row].append(glyph)
                }
            }
            var lines: [Line] = []
            for (band, glyphs) in zip(bands, glyphRows) {
                var regions: [CGRect] = []
                for glyph in glyphs.sorted(by: { $0.minX < $1.minX }) {
                    if let last = regions.last, glyph.minX - last.maxX <= 7 {
                        regions[regions.count - 1] = last.union(glyph)
                    } else {
                        regions.append(glyph)
                    }
                }
                let words = regions.flatMap { region -> [Word] in
                    let rect = CGRect(x: region.minX - 0.4, y: band.midY - 3.5,
                                      width: region.width + 0.8, height: 7)
                    guard let content = page.selection(for: rect)?.string else { return [] }
                    let tokens = content.split(whereSeparator: \.isWhitespace)
                    let count = max(1, tokens.joined(separator: " ").count)
                    let width = region.width / CGFloat(count)
                    var offset: CGFloat = 0
                    return tokens.map { token in
                        let left = region.minX - box.minX + offset
                        let right = left + width * CGFloat(token.count)
                        offset += width * CGFloat(token.count + 1)
                        return Word(text: String(token), left: left, right: right, y: band.midY - box.minY)
                    }
                }
                if !words.isEmpty { lines.append(Line(words: words)) }
            }
            extracted.append(lines)
        }
        guard raw.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw ImportError.unreadable
        }
        pages = extracted
        rawPages = raw
        scannedPages = scans
    }

    func verifyPageNumbers() throws {
        let last = (rawPages.lastIndex { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? 0) + 1
        for (index, text) in rawPages.enumerated() {
            for match in Self.matches(#"\bpage\s*:?\s*(\d+)\s*(?:of|/)\s*(\d+)"#, in: text) {
                guard Int(match.groups[1]) == index + 1, Int(match.groups[2]) == last else { throw ImportError.invalidPages(index + 1) }
            }
        }
    }

    struct Match {
        let groups: [String]
        let range: NSRange
    }

    static func matches(_ pattern: String, in string: String,
                        options: NSRegularExpression.Options = [.caseInsensitive]) -> [Match] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let source = string as NSString
        return regex.matches(in: string, range: NSRange(location: 0, length: source.length)).map { match in
            Match(groups: (0..<match.numberOfRanges).map {
                let range = match.range(at: $0)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }, range: match.range)
        }
    }

    static func identity(_ bank: String, _ account: String) -> (id: String, label: String) {
        let id = SHA256.hash(data: Data("\(bank):\(account)".utf8)).map { String(format: "%02x", $0) }.joined()
        return (id, account.isEmpty ? bank : "\(bank) ••\(account.suffix(4))")
    }

    static let money = #"[-+]?\s*(?:AUD\s*)?\$?\s*[-+]?\d[\d,]*\.\d{2}(?:\s*(?:CR|DR)|[-+])?"#

    static func cents(_ value: String) -> Int64? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if text == "NIL" { return 0 }
        let negative = text.hasSuffix("DR") || text.hasSuffix("-") || (text.hasPrefix("(") && text.hasSuffix(")"))
        let clean = text.replacingOccurrences(of: #"\s|,|\$|AUD|CR|DR|[()]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\d)[-+]$"#, with: "", options: .regularExpression)
        guard clean.range(of: #"^[-+]?\d{1,11}\.\d{2}$"#, options: .regularExpression) != nil,
              let amount = Int64(clean.replacingOccurrences(of: ".", with: "")) else { return nil }
        return negative ? -abs(amount) : amount
    }

    static func amounts(_ text: String) -> [Int64] {
        matches(#"(?<![\d.])(?:"# + money + #")(?![\d.])|\bNil\b"#, in: text).compactMap { cents($0.groups[0]) }
    }

    static let datePart = #"(?:\d{1,2}(?:st|nd|rd|th)?\s*[A-Za-z]{3,9}(?:\s*\d{2,4})?|\d{1,2}[/.-]\d{1,2}(?:[/.-]\d{2,4})?)"#
    static let monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    struct Period: Hashable {
        let start: String
        let end: String

        func contains(_ date: String) -> Bool { start <= date && date <= end }
    }

    private static func components(_ token: String) -> (day: Int, month: Int, year: Int?)? {
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let numeric = matches(#"^(\d{1,2})[/.-](\d{1,2})(?:[/.-](\d{2,4}))?$"#, in: value).first
        let named = matches(#"^(\d{1,2})(?:st|nd|rd|th)?[\s-]*([A-Za-z]{3,9})(?:\s*(\d{2,4}))?$"#, in: value).first
        guard let groups = (numeric ?? named)?.groups, let day = Int(groups[1]) else { return nil }
        let month = numeric == nil ? monthNames.firstIndex(of: String(groups[2].lowercased().prefix(3))).map { $0 + 1 } : Int(groups[2])
        guard let month else { return nil }
        let year = Int(groups[3]).map { groups[3].count == 2 ? $0 + 2000 : $0 }
        return (day, month, year)
    }

    static func date(year: Int, month: Int, day: Int) -> String? {
        guard (1900...2199).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let token = String(format: "%04d-%02d-%02d", year, month, day)
        let formatter = StatementDate.formatter("yyyy-MM-dd")
        guard let date = formatter.date(from: token), formatter.string(from: date) == token else { return nil }
        return token
    }

    static func transactionDay(_ token: String, period: Period) throws -> String? {
        guard let match = components(token) else { return nil }
        guard let low = Int(period.start.prefix(4)), let high = Int(period.end.prefix(4)) else { throw ImportError.incomplete }
        let years = match.year.map { [$0] } ?? Array(low...high)
        let candidates = years.compactMap { date(year: $0, month: match.month, day: match.day) }.filter(period.contains)
        guard candidates.count == 1 else { throw ImportError.incomplete }
        return candidates[0]
    }

    static func period(_ text: String, monthlyUp: Bool = false) throws -> Period {
        if monthlyUp, !text.localizedCaseInsensitiveContains("interim statement"),
           let months = matches(#"\b([A-Za-z]{3,9})(?:\s*[-–]\s*([A-Za-z]{3,9}))?\s+(\d{4})\s+Statement\b"#, in: text).first?.groups,
           let year = Int(months[3]),
           let first = monthNames.firstIndex(of: String(months[1].lowercased().prefix(3))),
           let last = monthNames.firstIndex(of: String((months[2].isEmpty ? months[1] : months[2]).lowercased().prefix(3))),
           let start = date(year: year - (first > last ? 1 : 0), month: first + 1, day: 1),
           let end = (28...31).reversed().compactMap({ date(year: year, month: last + 1, day: $0) }).first {
            return Period(start: start, end: end)
        }
        let range = "(" + datePart + #")\s*(?:TO|[-–—])\s*("# + datePart + ")"
        let separate = #"(?m)(?:statement\s+(?:starts|begins|start date)|^\s*(?:starts|from))\s*:?\s*("# + datePart
            + #")\s*[^\n]*\n(?:[^\n]*\n){0,8}?(?:statement\s+(?:ends|end date)|\bends|^\s*to)\s*:?\s*("# + datePart + ")"
        let starts = matches(separate, in: text)
        let labelled = matches(#"(?:statement\s+period|statement\s+number\s+\d+|\bperiod)\s*:?\s*(?:from\s+)?"# + range, in: text)
        let matches = !starts.isEmpty ? starts : !labelled.isEmpty ? labelled : Self.matches(range, in: text)
        let found = Set(matches.compactMap { match -> Period? in
            guard let first = components(match.groups[1]), let last = components(match.groups[2]),
                  let year = last.year, let end = date(year: year, month: last.month, day: last.day),
                  let tentative = date(year: first.year ?? year, month: first.month, day: first.day) else { return nil }
            let start = first.year == nil && tentative > end ? date(year: year - 1, month: first.month, day: first.day) : tentative
            guard let start, start <= end else { return nil }
            return Period(start: start, end: end)
        })
        guard found.count == 1, let period = found.first else { throw ImportError.missing("a unique start and end date") }
        return period
    }

    func accountNumber(for bank: String, allowUnnamed: Bool = false) throws -> String {
        let text = rawPages.joined(separator: "\n")
        let label = #"\baccount\s*(?:number|no\.?|#)"#
        var numbers = Set(Self.matches(label + #"\s*:?\s*([0-9][0-9 \t-]{4,30}[0-9])"#, in: text)
            .map { $0.groups[1].filter(\.isNumber) })
        numbers.formUnion(Self.matches(#"(?m)^\s*account\s*:?\s*([0-9][0-9 \t-]{5,20}[0-9])\s*$"#, in: text)
            .map { $0.groups[1].filter(\.isNumber) })
        var bsbs = Set(Self.matches(#"\b(?:BSB(?:\s+number)?|branch number)\s*:?\s*(\d{3}[ -]?\d{3})\b"#, in: text)
            .map { $0.groups[1].filter(\.isNumber) })
        for page in pages {
            for (row, next) in zip(page, page.dropFirst()) where row.y - next.y <= 25 {
                guard row.text.lowercased().contains("bsb"),
                      !Self.matches(label, in: row.text).isEmpty,
                      let heading = row.words.first(where: { $0.text.lowercased() == "account" }) else { continue }
                let bsb = next.words.filter { $0.right <= heading.left + 3 }.map(\.text).joined(separator: " ")
                if bsb.range(of: #"^\d{3}[ -]?\d{3}$"#, options: .regularExpression) != nil {
                    bsbs.insert(bsb.filter(\.isNumber))
                }
                let candidate = next.words.drop(while: { $0.left < heading.left - 5 })
                    .prefix(while: { $0.text.range(of: #"^[\d-]+$"#, options: .regularExpression) != nil })
                    .map(\.text).joined().filter(\.isNumber)
                if candidate.count >= 6 { numbers.insert(candidate) }
            }
        }
        if numbers.isEmpty && allowUnnamed { return "" }
        if bank == "Betashares Direct" || bank == "BOQ" {
            let cover = pages[0].map(\.text).joined(separator: "\n")
            let direct = Self.matches(#"(?m)^Account number\s*:?\s*(?:\d{3}-?\d{3}\s+)?(\d{6,})$"#, in: cover)
            if direct.isEmpty && bank == "BOQ",
               let stacked = Self.matches(#"Account number\s*:?\s*(?:\d{3}-?\d{3}\s+)?(\d{6,})(?!\d)"#, in: rawPages[0]).first {
                return stacked.groups[1]
            }
            guard direct.count == 1 else { throw ImportError.missingAccount }
            return direct[0].groups[1]
        }
        guard numbers.count == 1, let number = numbers.first else { throw ImportError.missingAccount }
        if number.count >= 8 { return number }
        guard number.count >= 6, bsbs.count == 1, let bsb = bsbs.first else { throw ImportError.missingAccount }
        return bsb + number
    }
}
