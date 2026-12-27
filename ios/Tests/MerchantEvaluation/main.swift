// Development-only, saved merchant rules disabled. Never print financial input.
import Foundation

struct Entry: Decodable {
    let description: String
    let category: String
    let debit: Bool
    let group: Int
}

struct Totals {
    var rows = 0
    var assigned = 0
    var correct = 0
    var deferred = 0
    var safeDeferrals = 0
    var falseAssignments = 0
    var correctTransfers = 0
    var wrongTransfers = 0

    mutating func score(_ result: Classification, against label: String) {
        rows += 1
        if result.review {
            deferred += 1
            if label == "Uncategorised" { safeDeferrals += 1 }
        } else {
            assigned += 1
            if result.category == label { correct += 1 }
            if result.category == "Transfers" {
                if label == "Transfers" { correctTransfers += 1 } else { wrongTransfers += 1 }
            }
            if label == "Uncategorised" { falseAssignments += 1 }
        }
    }

    func report() {
        print("rows", rows, "assigned", assigned, "correct", correct, "errors", assigned - correct,
              "review", deferred, "safe review", safeDeferrals, "unsafe guesses", falseAssignments,
              "right transfers", correctTransfers, "false transfers", wrongTransfers)
    }
}

func measure(_ examples: [Entry]) {
    var aggregate = Totals()
    var merchants = [Int: Totals]()
    var source = [String: Totals]()
    var category = [String: Totals]()
    var reasons = [String: Int]()
    let known = Set(DashboardPayload.deviceCategories)
    var tiers = [CategoryReview.Tier: Totals]()
    var batches = [String: Set<String>]()
    var numbered = 0
    for (index, entry) in examples.enumerated() {
        let row = Transaction(date: "2026-06-05", description: entry.description,
                              cents: entry.debit ? -100 : 100, balanceCents: 0)
        let engine = TransactionClassifier(row)
        let result = engine.decision
        let tier = CategoryReview.tier(status: result.review ? "review" : "auto", category: result.category,
                                       suggestion: result.suggestion ?? (result.review ? nil : result.category),
                                       score: result.confidence, source: result.source)
        tiers[tier, default: Totals()].score(result, against: entry.category)
        if tier != .high {
            let abn = BusinessNumber.read(entry.description)
            if abn != nil { numbered += 1 }
            let group = CategoryReview.groupingKey(id: String(index), merchant: engine.ruleKey,
                                                   abn: abn, order: .abn, expense: result.kind == "expense" && entry.debit)
            batches[group, default: []].insert(entry.category)
        }
        let label = known.contains(result.category) ? result.category : "other"
        aggregate.score(result, against: entry.category)
        merchants[entry.group, default: Totals()].score(result, against: entry.category)
        source[result.source, default: Totals()].score(result, against: entry.category)
        category[label, default: Totals()].score(result, against: entry.category)
        if result.category != entry.category {
            let reason = known.contains(entry.category) ? entry.category : "unsupported"
            reasons[reason + " / " + result.source, default: 0] += 1
        }
    }
    if CommandLine.arguments.contains("--workload") {
        print("Single-transaction workload simulation", examples.count, "transactions")
        for tier in CategoryReview.Tier.allCases {
            print(tier.rawValue, tiers[tier]?.rows ?? 0)
        }
        print("Pending groups", batches.count, "review rows with a labelled ABN", numbered)
        return
    }
    aggregate.report()
    for tier in CategoryReview.Tier.allCases {
        guard let bucket = tiers[tier] else { continue }
        print("tier", tier.rawValue, "rows", bucket.rows, "correct assignments", bucket.correct, "assigned", bucket.assigned)
    }
    print("review groups", batches.count, "mixed labels", batches.values.filter { $0.count > 1 }.count,
          "with valid ABN (rows)", numbered)
    if !merchants.isEmpty {
        let accuracy = merchants.values.map { Double($0.correct) / Double($0.rows) }
        print("groups", merchants.count, "correct (equal weight)", accuracy.reduce(0, +) / Double(accuracy.count))
    }
    for (name, counts) in category.sorted(by: { $0.key < $1.key }) where counts.assigned > 0 {
        print("precision", name, counts.correct, "/", counts.assigned)
    }
    for (value, result) in source.sorted(by: { $0.key < $1.key }) {
        print("source", value, result.correct, "/", result.assigned, "review", result.deferred)
    }
    if CommandLine.arguments.contains("--development") {
        for (reason, count) in reasons.sorted(by: { $0.key < $1.key }) { print("reason", reason, count) }
    }
}

do {
    let records = try JSONDecoder().decode([Entry].self, from: FileHandle.standardInput.readDataToEndOfFile())
    guard !records.isEmpty else { throw DashboardError.invalidExport }
    measure(records)
} catch {
    print("Invalid input for local evaluation.")
    exit(1)
}
