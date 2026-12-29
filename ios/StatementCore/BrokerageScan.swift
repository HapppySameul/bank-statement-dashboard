import Foundation
import Vision
import CoreML
import ImageIO

struct BrokerageScan: Identifiable, Sendable {
    struct Position: Identifiable, Sendable {
        let id = UUID()
        var symbol = ""
        var value = ""
        var quantity = ""
        var weight = ""
        var exchange = ""
        var quote = ""
    }

    struct Cell {
        let text: String
        let box: CGRect
        var key: String { text.lowercased().filter { !$0.isWhitespace && $0 != ":" && $0 != "：" } }
    }

    static let brokers = ["IBKR", "Betashares Direct", "Guotai Haitong Securities"]
    let id = UUID()
    var suggestion = ""
    var broker = ""
    var other = ""
    var observed = ""
    var account = ""
    var currency = ""
    var total = ""
    var cash = ""
    var market = ""
    var available = ""
    var positions: [Position] = []
    var warning = ""
    var combined = false
    var checked = false

    static func recognize(_ data: Data) throws -> Self {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3600
              ] as CFDictionary) else { throw ImportError.unsupported }
        let request = ScannedStatement.literalRequest()
        #if os(macOS) || targetEnvironment(simulator)
        request.revision = VNRecognizeTextRequestRevision3
        for (stage,devices) in try request.supportedComputeStageDevices {
            if let cpu = devices.first(where: { if case .cpu = $0 { return true }; return false }) {
                request.setComputeDevice(cpu, for: stage)
            }
        }
        #endif
        let supported = try request.supportedRecognitionLanguages()
        let languages = ["en-US", "zh-Hans", "en-AU"].filter(supported.contains)
        guard !languages.isEmpty else { throw ImportError.unsupported }
        func read(_ preferred: [String]) throws -> Self {
            request.recognitionLanguages = preferred
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            var uncertain = false
            let cells = (request.results ?? []).compactMap { observation -> Cell? in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                let low = candidate.confidence < 0.85
                if low { uncertain = true }
                let hold = low && candidate.string.contains(where: \.isNumber)
                return Cell(text: hold ? "?" : candidate.string, box: observation.boundingBox)
            }
            var draft = parse(cells)
            if uncertain { draft.warning = "Low confidence. Uncertain numbers withheld. Verify labels and positions." }
            return draft
        }
        var draft = try read(languages)
        if draft.total.isEmpty && draft.suggestion.isEmpty && languages.contains("zh-Hans"),
           let chinese = try? read(["zh-Hans"] + languages.filter { $0 != "zh-Hans" }),
           !chinese.total.isEmpty || chinese.positions.count > draft.positions.count {
            draft = chinese
        }
        if !languages.contains("zh-Hans") || !languages.contains(where: { $0.hasPrefix("en") }) {
            draft.warning = "Some recognition languages are unavailable. Check every field."
        }
        return draft
    }

    // Reject abbreviated values, percentages, broken grouping and locale ambiguity.
    static func amount(_ raw: String, precision: Int = 2) -> String? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        let pattern = #"^-?[$¥￥]?(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]{1,"# + String(precision) + #"})?$"#
        guard value.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return value.filter { !",$¥￥".contains($0) }
    }

    static func percentage(_ raw: String) -> String? {
        guard raw.hasSuffix("%") else { return nil }
        return amount(String(raw.dropLast()), precision: 4)
    }

    static func pasted(_ text: String) -> Self {
        let lines = text.split(whereSeparator: \.isNewline)
        guard text.count <= 30_000, lines.count <= 300 else {
            return Self(warning: "Paste rejected. Use at most 30,000 characters and 300 rows.")
        }
        let cells = lines.enumerated().flatMap { i,line in
            line.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\t" || $0 == "|" }).enumerated().map { j,part in
                Cell(text: String(part).trimmingCharacters(in: .whitespaces),
                     box: CGRect(x: Double(j)*0.2, y: 1-Double(i)*0.003, width: 0.15, height: 0.001))
            }
        }
        return parse(cells)
    }

    static func parse(_ cells: [Cell]) -> Self {
        var result = Self()
        var rows: [[Cell]] = []
        for cell in cells.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let first = rows.last?.first,
               first.box.midY - cell.box.midY < min(first.box.height, cell.box.height) * 0.55 {
                rows[rows.count - 1].append(cell)
            } else { rows.append([cell]) }
        }
        rows = rows.map { $0.sorted { $0.box.minX < $1.box.minX } }
        result.observed = rows.map { $0.map(\.text).joined(separator: "   ") }.joined(separator: "\n")
        let text = cells.map(\.key).joined(separator: " ")
        let brands = [["ibkr","interactivebrokers"], ["betashares"], ["国泰海通"]]
        let found = brands.indices.filter { i in brands[i].contains(where: text.contains) }
        if found.count == 1 { result.suggestion = brokers[found[0]] }
        let totals = ["netliquidationvalue","netliquidation","accountvalue","portfoliovalue","totalvalue","totalassets","总资产"]
        let cash = ["cash","cashtotal","totalcash","cashbalance","现金余额"]
        let available = ["可用","可用资金"]
        let market = ["总市值"]
        let labels = totals + cash + available + market + ["dailypl","dailyp&l","unrealizedp&l","回本涨幅"]
        func extract(_ keys: [String]) -> String {
            var candidates: [String] = []
            for (i,row) in rows.enumerated() {
                for (j,cell) in row.enumerated() {
                    if keys.contains(cell.key) {
                        let next = row.dropFirst(j+1)
                        if next.count == 1, j == 0, let raw = next.first?.text, let n = amount(raw) {
                            candidates.append(n)
                        } else if i+1 < rows.count, row.allSatisfy({ labels.contains($0.key) }),
                                  rows[i+1].count == row.count,
                                  cell.box.midY - rows[i+1][j].box.midY < cell.box.height * 3.5,
                                  abs(cell.box.midX - rows[i+1][j].box.midX) < 0.09,
                                  let n = amount(rows[i+1][j].text) {
                            candidates.append(n)
                        } else { candidates.append("") }
                    } else if row.count == 1, let split = cell.text.lastIndex(where: { " :：".contains($0) }) {
                        let key = Cell(text: String(cell.text[..<split]), box: cell.box).key
                        if keys.contains(key) { candidates.append(amount(String(cell.text[cell.text.index(after: split)...])) ?? "") }
                    }
                }
            }
            return candidates.count == 1 ? candidates[0] : ""
        }
        result.total = extract(totals)
        result.cash = extract(cash)
        result.available = extract(available)
        result.market = extract(market)
        for (i,header) in rows.enumerated() {
            func column(_ names: [String]) -> Int? {
                let indices = header.indices.filter { names.contains(header[$0].key) }
                return indices.count == 1 ? indices[0] : nil
            }
            guard let ticker = column(["symbol","ticker","instrument","证券代码","代码","name"]),
                  header.count > 1 else { continue }
            let money = column(["marketvalue","mktvalue","mktval","holdingvalue","value","市值"])
            let weight = column(["weight","weight%","allocation","占比"])
            guard let value = money ?? weight else { continue }
            let qty = column(["quantity","qty","position","持仓","数量"])
            for row in rows.dropFirst(i+1) {
                guard row.count == header.count, row.indices.allSatisfy({ abs(row[$0].box.midX - header[$0].box.midX) < 0.075 }),
                      row[ticker].text.range(of: #"^(?:[A-Z][A-Z0-9.-]{0,9}|[0-9]{6})$"#, options: .regularExpression) != nil,
                      !["TOTAL","CASH","USD","AUD","CNY"].contains(row[ticker].text),
                      let n = money == nil ? percentage(row[value].text) : amount(row[value].text) else {
                    result.warning = "Stopped at an unclear row. Check all positions against the image."
                    break
                }
                let quantity = qty.flatMap { amount(row[$0].text, precision: 8) } ?? ""
                result.positions.append(Position(symbol: row[ticker].text, value: money == nil ? "" : n,
                                                 quantity: quantity, weight: money == nil ? n : ""))
            }
            break
        }
        if result.total.isEmpty || result.positions.isEmpty || cells.contains(where: { $0.text == "?" }) {
            result.warning = "Incomplete or uncertain scan. Compare with the image and fill missing fields."
        }
        return result
    }
}

extension BrokerageScan {
    struct Issue: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    static func snapshot(_ scans: [Self], date: String, rates: [String:String],
                         fxDate: String, source: String) throws -> String {
        func number(_ text: String, precision: Int = 2) throws -> NSDecimalNumber {
            guard let digits = amount(text, precision: precision), digits.count <= 20,
                  let value = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")),
                  abs(value) < 1_000_000_000_000 else { throw Issue("Check amounts and quantities. Use a decimal point and full values.") }
            return NSDecimalNumber(decimal: value)
        }
        func valid(_ day: String) -> Bool {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.dateFormat = "yyyy-MM-dd"
            guard let parsed = formatter.date(from: day) else { return false }
            return formatter.string(from: parsed) == day && parsed <= Date()
        }
        guard !scans.isEmpty, valid(date) else { throw Issue("Enter the screenshots’ date as YYYY-MM-DD. Use one date per snapshot.") }
        var fx: [String:NSDecimalNumber] = ["AUD": .one]
        var seen = Set<String>()
        var accounts: [[String:Any]] = []
        for scan in scans {
            let name = scan.account.trimmingCharacters(in: .whitespacesAndNewlines)
            let broker = (scan.broker == "Other" ? scan.other : scan.broker).trimmingCharacters(in: .whitespacesAndNewlines)
            let compact = broker.lowercased().filter { $0.isLetter || $0.isNumber }
            guard !compact.isEmpty, scan.broker != "Other" || !["ibkr","interactivebrokers","betashares","guotaihaitong","国泰海通"].contains(where: compact.contains) else {
                throw Issue("Choose a listed broker or enter a distinct broker name.")
            }
            guard !name.isEmpty, ["AUD","USD","CNY"].contains(scan.currency),
                  scan.broker != brokers[2] || scan.currency == "CNY" else {
                throw Issue("Choose a broker, enter an account label and confirm currency. Guotai requires CNY.")
            }
            guard seen.insert(compact).inserted else {
                throw Issue("Possible duplicate. Keep one total per broker. Remove extra photos and combine missing positions manually.")
            }
            guard scan.checked, scan.broker != "IBKR" || scan.combined else {
                throw Issue("Confirm each photo and IBKR account coverage. Never add individual accounts to a combined total.")
            }
            if scan.currency != "AUD" {
                guard valid(fxDate), fxDate <= date, !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let raw = rates[scan.currency], let rate = try? number(raw, precision: 12), rate.doubleValue > 0 else {
                    throw Issue("Enter AUD per foreign unit, FX source and rate date on or before the snapshot.")
                }
                fx[scan.currency] = rate
            }
            var symbols = Set<String>()
            let total = try number(scan.total)
            var weights = Decimal.zero
            let holdings = try scan.positions.map { p -> [String:Any] in
                let symbol = p.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                let exchange = p.exchange.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                let quote = p.quote.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                guard quote.isEmpty || quote.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil else {
                    throw Issue("Enter a three-letter quote currency or leave it unresolved.")
                }
                guard !symbol.isEmpty, symbols.insert(symbol + "|" + exchange).inserted else { throw Issue("Check blank or repeated holding symbols.") }
                var row: [String:Any] = ["symbol": symbol, "exchange": exchange, "quote_currency": quote]
                if !p.weight.isEmpty {
                    let w = try number(p.weight, precision: 4).decimalValue
                    weights += w
                    guard w >= 0, weights <= 100, total.doubleValue > 0, p.value.isEmpty else {
                        throw Issue("Enter a value or a weight per position. Weights require a positive total and cannot exceed 100%.")
                    }
                    var computed = total.decimalValue * w / 100
                    var rounded = Decimal.zero
                    NSDecimalRound(&rounded, &computed, 2, .plain)
                    row["market_value"] = NSDecimalNumber(decimal: rounded)
                    row["reported_weight_percent"] = NSDecimalNumber(decimal: w)
                } else { row["market_value"] = try number(p.value) }
                if !p.quantity.isEmpty { row["quantity"] = try number(p.quantity, precision: 8) }
                return row
            }
            var account: [String:Any] = ["broker": broker, "account_hint": name, "currency": scan.currency,
                "account_value": total, "source_ref": "Reviewed capture"]
            if !holdings.isEmpty { account["holdings"] = holdings }
            if !scan.cash.isEmpty { account["cash"] = try number(scan.cash) }
            if !scan.market.isEmpty { account["reported_market_value"] = try number(scan.market) }
            accounts.append(account)
        }
        let info: [String:Any] = ["source": fx.count == 1 ? "AUD only" : source,
                                  "as_of": fx.count == 1 ? date : fxDate, "aud_per_unit": fx]
        let doc: [String:Any] = ["version": 1, "as_of": date, "source": "On-device capture review",
                                 "accounts": accounts, "fx": info]
        return String(decoding: try JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys]), as: UTF8.self)
    }
}
