import Foundation

/// Only an explicitly labelled ABN can identify a business. A receipt number
/// with a valid checksum is still a receipt number.
enum BusinessNumber {
    private static let field = try! NSRegularExpression(
        pattern: #"(?i)\bA\.?B\.?N\.?\s*[:#-]?\s*([0-9](?:[ -]?[0-9]){10})(?![0-9A-Za-z])"#
    )

    static func read(_ description: String) -> String? {
        guard description.localizedCaseInsensitiveContains("abn") || description.localizedCaseInsensitiveContains("a.b.n")
        else { return nil }
        let matches = field.matches(in: description, range: NSRange(description.startIndex..., in: description))
        guard matches.count == 1, let first = matches.first, let range = Range(first.range(at: 1), in: description) else {
            return nil
        }
        let digits = description[range].compactMap(\.wholeNumberValue)
        guard digits.count == 11, digits[0] > 0 else { return nil }
        let weights = [10, 1, 3, 5, 7, 9, 11, 13, 15, 17, 19]
        let sum = zip(digits, weights).reduce(-10) { $0 + $1.0 * $1.1 }
        return sum % 89 == 0 ? digits.map(String.init).joined() : nil
    }
}

struct CategoryReview: Sendable {
    enum Tier: String, Codable, CaseIterable, Identifiable, Sendable {
        case high = "High confidence"
        case check = "Check suggestion"
        case manual = "Choose a category"
        case confirmed = "Reviewed"
        var id: Self { self }
    }

    enum Order: String, Codable, Sendable, CaseIterable, Identifiable {
        case merchant = "Merchant"
        case abn = "ABN"
        var id: Self { self }
    }

    struct Item: Codable, Identifiable, Sendable, Equatable {
        let id: String
        let merchant: String
        let description: String
        let abn: String?
        let key: String
        let hasMerchantScope: Bool
        let date: String
        let account: String
        var sourceCurrency = "AUD"
        let amount: Double
        let kind: String
        let category: String
        var reason: String
        var score: Double
        var tier: Tier
        var suggestion: String?
        var source = ""
        var isExpense: Bool { kind == "expense" && amount < 0 }
    }

    struct Group: Identifiable, Sendable {
        let id: String
        let items: [Item]
        let totalCents: Double

        init(id: String, items: [Item]) {
            self.id = id
            self.items = items
            totalCents = items.reduce(0.0) { $0 + ($1.amount * 100).rounded() }
        }

        var first: Item { items[0] }

        func canRemember(in order: Order) -> Bool {
            items.allSatisfy { item in
                item.isExpense && item.tier != .confirmed &&
                    (item.hasMerchantScope || (order == .abn && item.abn != nil))
            }
        }

        var suggestion: String? {
            let suggestions = Set(items.compactMap(\.suggestion))
            return suggestions.count == 1 ? suggestions.first : nil
        }
    }

    static func tier(status: String?, category: String, suggestion: String?, score: Double, source: String) -> Tier {
        if status == "reviewed", category != "Uncategorised" { return .confirmed }
        if suggestion == nil { return .manual }
        if status == "auto", (0.95...1).contains(score),
           ["statement", "paired_transfer", "merchant_rule"].contains(source) {
            return .high
        }
        return .check
    }

    static func groupingKey(id: String, merchant: String, abn: String?, order: Order, expense: Bool) -> String {
        guard expense else { return "row/" + id }
        if order == .abn, let abn { return "abn/" + abn }
        guard !merchant.isEmpty else { return "row/" + id }
        return "merchant/" + merchant + "/" + (abn ?? "")
    }

    let categories: [String]
    let items: [Item]

    init(_ payload: DashboardPayload, edits: DashboardEdits) throws {
        try self.init(rawRows: payload.transactionRows(), names: payload.categoryNames(), edits: edits)
    }

    init(rawRows: [[String: Any]], names: [String], edits: DashboardEdits) throws {
        // A past review may offer a shortcut. Only an explicit future rule
        // can categorise another import automatically.
        struct PriorChoice: Hashable {
            let account: String
            let merchant: String
            let number: String?
        }
        var choices = [PriorChoice: Set<String>]()
        var scopes = [Int: PriorChoice]()
        categories = names.filter { $0 != "Uncategorised" }.sorted()
        var rows = [Item]()
        for raw in rawRows {
            let row = edits.applying(to: raw)
            guard let id = row["transaction_id"] as? String else { throw DashboardError.invalidExport }
            let text = row["raw_description"] as? String ?? ""
            let merchant = row["merchant"] as? String ?? "Unknown merchant"
            let key = row["merchant_key"] as? String ?? TransactionClassifier.previousRuleKey(merchant) ?? ""
            let category = row["category"] as? String ?? "Uncategorised"
            let status = row["review_status"] as? String
            let source = row["category_source"] as? String ?? ""
            let score = row["confidence"] as? Double ?? 0
            let proposed = row["suggested_category"] as? String
            let suggestion = [proposed, category].compactMap { $0 }.first { $0 != "Uncategorised" && names.contains($0) }
            let tier = Self.tier(status: status, category: category, suggestion: suggestion, score: score, source: source)
            let abn = BusinessNumber.read(text)
            if row["kind"] as? String == "expense", !key.isEmpty,
               let account = row["rule_account"] as? String, !account.isEmpty {
                let scope = PriorChoice(account: account, merchant: key, number: abn)
                if tier == .confirmed, source == "dashboard_manual", names.contains(category) {
                    choices[scope, default: []].insert(category)
                } else if tier == .manual && source == "unmatched" {
                    scopes[rows.count] = scope
                }
            }
            rows.append(Item(id: id, merchant: merchant, description: text, abn: abn,
                             key: key, hasMerchantScope: !key.isEmpty && DashboardEdits.reviewScope(raw, order: .merchant) != nil,
                             date: row["date"] as? String ?? "", account: row["account"] as? String ?? "",
                             sourceCurrency: (row["currency"] as? String)?.uppercased() ?? "AUD",
                             amount: row["signed_amount"] as? Double ??
                                ((row["credit"] as? Double ?? 0) - (row["debit"] as? Double ?? 0)),
                             kind: row["kind"] as? String ?? "unknown", category: category,
                             reason: row["subcategory"] as? String ?? "", score: score, tier: tier, suggestion: suggestion, source: source))
        }
        for (index, scope) in scopes {
            guard let prior = choices[scope], prior.count == 1, let label = prior.first else { continue }
            rows[index].suggestion = label
            rows[index].reason = "Previous choice for this merchant on this account"
            rows[index].tier = .check
        }
        items = rows
    }

    func groups(by order: Order, tier: Tier? = nil) -> [Group] {
        // Separate identities with different ABNs, even when their trading names match.
        let grouped = Dictionary(grouping: items.filter { item in
            if let tier { return item.tier == tier }
            return item.tier == .check || item.tier == .manual
        }) { item in
            Self.groupingKey(id: item.id, merchant: item.key, abn: item.abn, order: order,
                             expense: item.isExpense && item.tier != .confirmed)
        }
        return grouped.map { key, items in
            Group(id: key, items: items.sorted { $0.date > $1.date })
        }.sorted { left, right in
            if abs(left.totalCents) != abs(right.totalCents) {
                return abs(left.totalCents) > abs(right.totalCents)
            }
            if order == .abn, left.first.abn != right.first.abn {
                return (left.first.abn ?? "~") < (right.first.abn ?? "~")
            }
            let comparison = left.first.merchant.localizedCaseInsensitiveCompare(right.first.merchant)
            return comparison == .orderedSame ? left.id < right.id : comparison == .orderedAscending
        }
    }
}
