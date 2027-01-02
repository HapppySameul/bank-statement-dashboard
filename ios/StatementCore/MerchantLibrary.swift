import Foundation

/// An explicitly selected desktop rules file. Keeps only the fields needed for
/// local matching. A statement, HTML snapshot or classifier output cannot seed it.
struct MerchantLibrary: Codable, Sendable {
    enum ReadError: LocalizedError {
        case unsupported, empty
        var errorDescription: String? {
            switch self {
            case .unsupported: "Choose a version 2 merchant_categories.json file under 2 MB."
            case .empty: "This file contains no eligible merchant rules."
            }
        }
    }

    struct Rule: Codable, Sendable {
        let phrase: String
        let category: String
        let qualifiers: [String]
        let confidence: Double
    }

    static let maxBytes = 2 * 1024 * 1024
    private let overrides: [String: String]
    private let aliases: [String: [Rule]]

    private var salaryPayers: Set<String>?
    var salaryCount: Int { salaryPayers?.count ?? 0 }
    var expensesOnly: Self { Self(overrides: overrides, aliases: aliases) }
    var overrideCount: Int { overrides.count }
    var aliasCount: Int { aliases.values.reduce(0) { $0 + $1.count } }
    var overridesOnly: Self { Self(overrides: overrides, aliases: [:]) }

    private struct Config: Decodable {
        let version: Int
        let manual_overrides: [String: Entry]?
        let aliases: [Entry]?
        struct Patterns: Decodable { let income_salary: [String]? }
        let rule_patterns: Patterns?
    }

    private struct Entry: Decodable {
        let category: String
        let canonical_merchant: String?
        let match: String?
        let requires: [String]?
        let confidence: Double?
        let review_status: String?
    }

    static func read(_ data: Data) throws -> Self {
        guard data.count <= maxBytes, let file = try? JSONDecoder().decode(Config.self, from: data),
              file.version == 2 else { throw ReadError.unsupported }
        func supported(_ category: String) -> Bool {
            DashboardPayload.deviceCategories.contains(category)
                && !["Transfers", "Investments", "Uncategorised", "Income"].contains(category)
        }
        func usable(_ text: String) -> Bool {
            (3...160).contains(text.count) && text.contains(where: \.isLetter)
                && !TransactionClassifier.genericMerchants.contains(text)
        }
        var exact = [String: String]()
        var conflicts = Set<String>()
        for (key, entry) in file.manual_overrides ?? [:] where supported(entry.category) {
            for value in [key, entry.canonical_merchant ?? key] {
                let name = TransactionClassifier.normalise(value)
                guard usable(name) else { continue }
                if let previous = exact[name], previous != entry.category { conflicts.insert(name) }
                exact[name] = entry.category
            }
        }
        for key in conflicts { exact.removeValue(forKey: key) }

        var groups = [String: [Rule]]()
        for alias in file.aliases ?? [] {
            guard supported(alias.category), let match = alias.match,
                  ["auto", "reviewed"].contains(alias.review_status ?? "auto") else { continue }
            let phrase = TransactionClassifier.normalise(match)
            let qualifiers = (alias.requires ?? []).map(TransactionClassifier.normalise)
            let score = alias.confidence ?? 0.95
            guard usable(phrase), (0.9...1).contains(score), qualifiers.count <= 8,
                  qualifiers.allSatisfy({ (1...80).contains($0.count) }),
                  let first = phrase.split(separator: " ").first else { continue }
            groups[String(first), default: []].append(Rule(phrase: phrase, category: alias.category,
                                                          qualifiers: qualifiers, confidence: score))
        }
        // Accept only bounded, literal multi-word payers. Never run imported regular expressions.
        let payers = Set((file.rule_patterns?.income_salary ?? []).compactMap { pattern -> String? in
            guard pattern.hasPrefix(#"\b"#), pattern.hasSuffix(#"\b"#), (10...100).contains(pattern.count) else { return nil }
            let name = String(pattern.dropFirst(2).dropLast(2))
            guard name.range(of: #"^[\p{L}\p{N}]+(?: [\p{L}\p{N}]+)+$"#, options: .regularExpression) != nil,
                  usable(TransactionClassifier.normalise(name)) else { return nil }
            return TransactionClassifier.normalise(name)
        })
        guard !exact.isEmpty || !groups.isEmpty || !payers.isEmpty else { throw ReadError.empty }
        return Self(overrides: exact, aliases: groups, salaryPayers: payers)
    }

    func decision(for key: String, text: String, fallback: Classification, credit: Bool = false) -> Classification? {
        if credit, fallback.kind == "unknown",
           salaryPayers?.contains(where: { text.contains(" " + $0 + " ") }) == true {
            return Classification("income", "Income", "Salary", 1, source: "income_salary")
        }
        guard !key.isEmpty, fallback.kind == "expense",
              ["merchant_alias", "category_rule", "unmatched"].contains(fallback.source) else { return nil }
        if let category = overrides[key] {
            guard category != fallback.category else { return nil }
            return Classification("expense", "Uncategorised", "Saved desktop choice", 0.7,
                                  source: "imported_override", review: true, suggestion: category)
        }
        // A generic alias must not shadow a specific service such as Coles Express.
        var match: Rule?
        let whole = " " + key + " "
        for token in Set(key.split(separator: " ")) {
            for rule in aliases[String(token)] ?? [] {
                guard fallback.source != "merchant_alias" || rule.phrase == key,
                      whole.contains(" " + rule.phrase + " "),
                      rule.qualifiers.allSatisfy({ text.contains(" " + $0 + " ") }) else { continue }
                if let match, match.category != rule.category {
                    return Classification("expense", "Uncategorised", "Conflicting merchant rules", 0,
                                          source: "ambiguous", review: true)
                }
                if match == nil || rule.confidence > (match?.confidence ?? 0) { match = rule }
            }
        }
        guard let match else { return nil }
        if fallback.source == "merchant_alias", match.category != fallback.category {
            return Classification("expense", "Uncategorised", "Check merchant alias", 0.4,
                                  source: "ambiguous", review: true, suggestion: match.category)
        }
        return Classification("expense", match.category, "Imported merchant alias", min(0.94, match.confidence),
                              source: "imported_alias")
    }
}

extension MerchantLibrary {
    var validForRecovery: Bool {
        let allowed = Set(DashboardPayload.deviceCategories).subtracting(["Transfers", "Investments", "Uncategorised", "Income"])
        return overrides.allSatisfy { !$0.key.isEmpty && allowed.contains($0.value) } &&
            aliases.allSatisfy { key, rules in
                rules.allSatisfy { rule in
                    rule.phrase.split(separator: " ").first.map(String.init) == key &&
                    allowed.contains(rule.category) && (0.9...1).contains(rule.confidence) &&
                    rule.qualifiers.count <= 8 && rule.qualifiers.allSatisfy { (1...80).contains($0.count) }
                }
            } && (salaryPayers ?? []).allSatisfy { !$0.isEmpty }
    }
}
