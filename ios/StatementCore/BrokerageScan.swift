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
    var weightBasis = ""
    var hasWeights: Bool { positions.contains { !$0.weight.isEmpty } }
    var weightBase: String {
        switch weightBasis {
        case "account": return total
        case "holdings": return market
        default: return ""
        }
    }
    var combined = false
    var individual = false
    var checked = false

    var reconciliationWarning: String? {
        func decimal(_ raw: String, _ precision: Int = 2) -> Decimal? {
            guard let number = Self.amount(raw, precision: precision), number.count <= 24 else { return nil }
            return Decimal(string: number, locale: Locale(identifier: "en_US_POSIX"))
        }
        guard let base = decimal(total) else { return nil }
        var sum = Decimal.zero
        for position in positions {
            if let weight = decimal(position.weight, 4) {
                guard let denominator = decimal(weightBase), denominator > 0 else {
                    return "Confirm whether weights refer to the account or reported holdings. Never use targets."
                }
                var raw = denominator * weight / 100
                var rounded = Decimal.zero
                NSDecimalRound(&rounded, &raw, 2, .plain)
                sum += rounded
            } else if let value = decimal(position.value) { sum += value }
            else { return "Some holding values are missing. Check the screenshot." }
        }
        if let market = decimal(market), !positions.isEmpty, market != sum {
            return "Holdings differ from reported market value. Check missing or duplicate rows."
        }
        if let cash = decimal(cash), let investments = decimal(market) ?? (positions.isEmpty ? nil : sum),
           investments + cash != base {
            return "Cash plus investments differs from the account total. Check coverage."
        }
        if !positions.isEmpty && sum > base && cash.isEmpty {
            return "Holdings exceed the total. Check units, currencies and missing cash."
        }
        return nil
    }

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
           !chinese.suggestion.isEmpty || !chinese.total.isEmpty || chinese.positions.count > draft.positions.count {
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
        guard found.count <= 1 else { return Self(observed: result.observed, warning: "Multiple brokers detected. Crop to one account.") }
        if let index = found.first, index != 1 || cells.contains(where: { $0.key == "betasharesdirect" }) ||
            (text.contains("holdings") && cells.contains(where: { $0.text.hasPrefix("A$") })) {
            result.suggestion = brokers[index]
            result.broker = result.suggestion
        }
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
            let weight = column(["weight","weight%","allocation","占比","accountweight","holdingsweight"])
            if money == nil, let weight {
                if text.contains("target") || text.contains("目标") {
                    result.warning = "Target weights are not current holdings."
                    break
                }
                if header[weight].key == "accountweight" { result.weightBasis = "account" }
                if header[weight].key == "holdingsweight" { result.weightBasis = "holdings" }
            }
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
        func ticker(_ raw: String) -> Bool {
            raw.range(of: #"^[A-Z][A-Z0-9.-]{0,9}$"#, options: .regularExpression) != nil &&
                !["CASH","TOTAL","AUD","USD","CNY"].contains(raw)
        }
        // Mobile cards show the ticker and account value above the fund name and return.
        if result.broker == brokers[1], let index = rows.firstIndex(where: { $0.first?.key == "holdings" }) {
            func aud(_ raw: String) -> String? {
                guard raw.hasPrefix("A$") else { return nil }
                return amount(String(raw.dropFirst(2)))
            }
            let headline = rows.prefix(index).compactMap { row in row.count == 1 ? aud(row[0].text) : nil }
            let portfolioHeader = rows.prefix(index).contains { row in
                row.count == 2 && row[0].text.hasSuffix("%") && row[1].text.contains("A$")
            }
            if headline.count == 1, portfolioHeader, result.total.isEmpty,
               !rows.prefix(index).flatMap({ $0 }).contains(where: { cash.contains($0.key) || $0.key.contains("p&l") }) {
                result.total = headline[0]
            }
            var conflicts = Set<String>()
            for row in rows.dropFirst(index+1) {
                let tokens = row.flatMap { $0.text.split(whereSeparator: \.isWhitespace).map(String.init) }
                guard let symbol = tokens.first, ticker(symbol) else { continue }
                if tokens.count == 1 || tokens.dropFirst().first == "?" {
                    result.warning = "Unclear holding amount. Check for missing rows."
                    continue
                }
                guard tokens[1].hasPrefix("A$") else { continue }
                let trailingReturn = tokens.count == 3 &&
                    tokens[2].range(of: #"^[+-]?[0-9]+(?:\.[0-9]+)?%$"#, options: .regularExpression) != nil
                guard tokens.count == 2 || trailingReturn, let value = aud(tokens[1]) else {
                    result.warning = "Unclear holding amount. Check for missing rows."
                    continue
                }
                if result.positions.contains(where: { $0.symbol == symbol }) || conflicts.contains(symbol) {
                    conflicts.insert(symbol)
                    result.positions.removeAll { $0.symbol == symbol }
                    result.warning = "Repeated ticker. Verify the holding before adding it."
                    continue
                }
                result.positions.append(Position(symbol: symbol, value: value))
            }
            if (cells.contains(where: { aud($0.text) != nil }) || !result.positions.isEmpty && text.contains("a$")) && !text.contains("usd") { result.currency = "AUD" }
        }
        if result.broker == brokers[2], text.contains("人民币账户") {
            result.currency = "CNY"
            func below(_ label: String) -> String {
                let matches = cells.filter { $0.key.hasPrefix(label) }
                guard matches.count == 1, let anchor = matches.first else { return "" }
                let values = cells.filter { abs($0.box.minX-anchor.box.minX) < 0.05 &&
                    (0.012...0.05).contains(anchor.box.midY-$0.box.midY) }
                return values.count == 1 ? amount(values[0].text) ?? "" : ""
            }
            if result.total.isEmpty { result.total = below("总资产") }
            if result.market.isEmpty { result.market = below("总市值") }
            if result.positions.isEmpty, let header = cells.first(where: { $0.key == "证券代码" }),
               let price = cells.first(where: { $0.key.hasPrefix("市值") && abs($0.box.midY-header.box.midY)<0.01 }) {
                for code in cells.sorted(by: { $0.box.midY > $1.box.midY })
                    where code.box.midY < header.box.midY && abs(code.box.minX-header.box.minX)<0.04 &&
                    code.text.range(of: #"^[0-9]{6}$"#, options: .regularExpression) != nil {
                    let nearby = cells.filter { abs($0.box.minX-price.box.minX)<0.05 &&
                        (0...0.023).contains(code.box.midY-$0.box.midY) }
                    result.positions.append(Position(symbol: code.text, value: nearby.count == 1 ? amount(nearby[0].text) ?? "" : ""))
                }
            }
        }
        // IBKR mobile may omit the logo and group exchange, value and units.
        if result.positions.isEmpty, let index = rows.firstIndex(where: { row in
            row.count == 3 && row[0].key.hasPrefix("instrument") && row[1].key.hasPrefix("mktval") && row[2].key == "position"
        }), text.contains("unrealizedp&l"), text.contains("cashbalances"), result.broker.isEmpty || result.broker == brokers[0] {
            result.broker = brokers[0]
            result.suggestion = result.broker
            for row in rows.dropFirst(index+1) {
                if row.first?.key == "cashbalances" { break }
                guard row.count >= 4, let symbol = row[0].text.split(separator: " ").first.map(String.init),
                      ticker(symbol), row[1].box.minX > 0.35, row[1].box.minX < 0.55 else { continue }
                let parts = row[1].text.split(separator: " ").map(String.init)
                guard let raw = parts.first, let value = amount(raw), parts.count <= 2 else { continue }
                let units = parts.count == 2 ? parts[1] : (row[2].box.minX < 0.70 ? row[2].text : "")
                result.positions.append(Position(symbol: symbol, value: value, quantity: amount(units, precision: 8) ?? ""))
            }
            if let line = rows.first(where: { $0.first?.key == "totalcash" }), line.count == 2,
               line[1].key.hasSuffix("marketvalue"), let raw = line[1].text.split(separator: " ").first {
                result.cash = amount(String(raw)) ?? ""
            }
        }
        if !result.total.isEmpty && !result.positions.isEmpty && result.currency.isEmpty {
            let codes = ["AUD","USD","CNY"].filter { code in cells.contains { $0.text == "Base Currency " + code } }
            if codes.count == 1 { result.currency = codes[0] }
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
        var seen = [String:Set<String>]()
        var accounts: [[String:Any]] = []
        for scan in scans {
            let name = scan.account.trimmingCharacters(in: .whitespacesAndNewlines)
            let broker = (scan.broker == "Other" ? scan.other : scan.broker).trimmingCharacters(in: .whitespacesAndNewlines)
            let compact = broker.precomposedStringWithCompatibilityMapping.lowercased().filter { $0.isLetter || $0.isNumber }
            guard !compact.isEmpty, scan.broker != "Other" || !["ibkr","interactivebrokers","betashares","guotaihaitong","国泰海通"].contains(where: compact.contains) else {
                throw Issue("Choose a listed broker or enter a distinct broker name.")
            }
            guard !name.isEmpty, ["AUD","USD","CNY"].contains(scan.currency),
                  scan.broker != brokers[2] || scan.currency == "CNY" else {
                throw Issue("Choose a broker, enter an account label and confirm currency. Guotai requires CNY.")
            }
            let key = scan.individual ? name.precomposedStringWithCompatibilityMapping.lowercased().filter { $0.isLetter || $0.isNumber } : ""
            guard !scan.individual || (!key.isEmpty && !scan.combined && !["combined","allaccounts","consolidated"].contains(where: key.contains)),
                  seen[compact].map({ !key.isEmpty && !$0.contains("") && !$0.contains(key) }) ?? true else {
                throw Issue("Use separate account IDs or one combined total. Check duplicate photos.")
            }
            seen[compact, default: []].insert(key)
            guard scan.checked, scan.broker != "IBKR" || scan.combined || scan.individual else {
                throw Issue("Confirm each photo and IBKR coverage. Never add individual accounts to a combined total.")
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
                    guard let denominator = try? number(scan.weightBase), denominator.decimalValue > 0 else {
                        throw Issue("Confirm a positive account or reported holdings value for current weights. Exclude targets.")
                    }
                    var computed = denominator.decimalValue * w / 100
                    row["weight_basis"] = scan.weightBasis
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
            if scan.hasWeights, let warning = scan.reconciliationWarning { throw Issue(warning) }
            account["incomplete"] = scan.cash.isEmpty || holdings.isEmpty || scan.reconciliationWarning != nil ||
                !scan.warning.isEmpty || (scan.weightBasis == "holdings" && weights < 100)
            if scan.individual {
                account["coverage"] = "individual"
                account["account_id"] = name
            }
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
