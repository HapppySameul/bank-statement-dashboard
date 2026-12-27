// Standalone local evaluation. Never print individual transactions or rules.
import Foundation

struct Example: Decodable {
    let date: String
    let account: String
    let text: String
    let debit: Bool
    let category: String
}

struct Score {
    var count = 0
    var answered = 0
    var correct = 0
    var pending = 0
    var precision: [String: [Int]] = [:]

    mutating func record(_ row: [String: Any], expected: String, categories: Set<String>) {
        count += 1
        if row["review_status"] as? String == "review" { pending += 1 }
        guard let label = row["category"] as? String, label != "Uncategorised" else { return }
        answered += 1
        if label == expected { correct += 1 }
        let name = categories.contains(label) ? label : "unsupported"
        precision[name, default: [0, 0]][label == expected ? 0 : 1] += 1
    }

    func report(_ scenario: String) {
        print(scenario, "rows", count, "assigned", answered, "correct", correct, "pending", pending)
        for key in precision.keys.sorted() {
            let results = precision[key]!
            print("  ", key, results[0], "of", results.reduce(0, +))
        }
    }
}

// The ledger and report are transient. Unit signs remove values while keeping
// account boundaries and posting order for scoped edit replay.
func replay(_ examples: [Example]) throws {
    guard examples.count >= 2 else { throw DashboardError.invalidExport }
    let ordered = examples.sorted { $0.date < $1.date }
    let pivot = ordered[ordered.count / 2].date
    let groups = Dictionary(grouping: ordered, by: \.account).sorted { $0.key < $1.key }
    var ledger = Ledger()
    for (account, items) in groups {
        var cents: Int64 = 0
        let rows = items.map { item in
            let signed: Int64 = item.debit ? -100 : 100
            cents += signed
            return Transaction(date: item.date, description: item.text, cents: signed, balanceCents: cents)
        }
        _ = try ledger.add(Statement(accountID: account, accountLabel: "Test",
                                     start: items.first!.date, end: items.last!.date,
                                     openingCents: 0, closingCents: cents, transactions: rows))
    }
    let labels = groups.flatMap(\.value)
    let payload = try DashboardPayload.local(ledger)
    let rows = try payload.transactionRows()
    let categories = Set(try payload.categoryNames())
    let days = Dictionary(grouping: rows.indices, by: { labels[$0].date }).sorted { $0.key < $1.key }
    var choices = DashboardEdits()
    var frozen = DashboardEdits()
    var plain = Score(), fixed = Score(), chronological = Score(), all = Score()
    var seen = [[String: Any]]()
    var accepted = 0
    for (day, indices) in days {
        for index in indices {
            let row = rows[index]
            let expected = labels[index].category
            all.record(row, expected: expected, categories: categories)
            if day >= pivot {
                plain.record(row, expected: expected, categories: categories)
                fixed.record(frozen.applying(to: row), expected: expected, categories: categories)
                chronological.record(choices.applying(to: row), expected: expected, categories: categories)
            }
            seen.append(row)
        }
        // All rows for a given day must be scored before any of that day's labels are revealed.
        let dayReport = try DashboardPayload(transactions: JSONSerialization.data(withJSONObject: seen),
                                             statements: payload.statements, categories: payload.categories,
                                             netWorth: payload.netWorth, generatedAt: payload.generatedAt)
        for index in indices {
            let category = labels[index].category
            guard categories.contains(category), rows[index]["kind"] as? String == "expense",
                  let merchant = rows[index]["merchant_key"] as? String, !merchant.isEmpty,
                  let id = rows[index]["transaction_id"] as? String else { continue }
            if try choices.save(category, for: id, in: dayReport, allFromMerchant: false, forFuture: true).futureRuleSaved {
                accepted += 1
            }
        }
        if day < pivot { frozen = choices }
    }
    print("Simulated opted-in saves", accepted)
    all.report("All corrections without personal rules")
    plain.report("Later rows without personal rules")
    fixed.report("Later rows with earlier rules")
    chronological.report("Later rows with end-of-day corrections")
}

do {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    try replay(JSONDecoder().decode([Example].self, from: input))
} catch {
    print("Review replay failed. Verify the local input format and date coverage.")
    exit(1)
}
