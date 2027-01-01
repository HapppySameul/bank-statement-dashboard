import Foundation

extension CategoryReview {
    /// Preserve group boundaries. Credits, uncertain directions and statement
    /// movements stay available through the individual review path.
    func cards(in order: Order) -> [Group] {
        groups(by: order).filter { group in
            group.items.allSatisfy { $0.isExpense && ($0.tier == .manual || $0.tier == .check) }
        }
    }

    /// Suggestions come from the existing evidence. The remaining tiles use
    /// familiar expense categories and the report's own vocabulary.
    func choices(for items: [Item], assisted: String? = nil) -> [String] {
        let eligible = categories.filter { $0 != "Income" && $0 != "Uncategorised" }
        let counts = Dictionary(grouping: items.compactMap(\.suggestion), by: { $0 }).mapValues(\.count)
        let ranked = counts.keys.sorted { a, b in
            counts[a] == counts[b] ? a < b : counts[a, default: 0] > counts[b, default: 0]
        }
        let common = ["Groceries", "Dining & Takeaway", "Transport", "Cafes & Drinks",
                      "Shopping", "Health", "General Retail", "Entertainment", "Utilities", "Travel"]
        var seen = Set<String>()
        let choices = [assisted].compactMap { $0 } + ranked + common + eligible
        return choices.filter { eligible.contains($0) && seen.insert($0).inserted }
    }
}

/// A bookmark for the existing grouped queue. Labels and future rules live
/// exclusively in DashboardEdits. A receipt identifies an explicit decision.
struct ReviewRound: Codable, Equatable, Sendable {
    private struct Receipt: Codable, Equatable, Sendable {
        let group: String
        let category: String
        let wasMissing: Bool
    }

    let order: CategoryReview.Order
    // Legacy bookmarks lack a session boundary. Keep the labels, never revive their receipts.
    var finished: Bool? = false
    var exceptions: Set<String>?
    func cards(in review: CategoryReview) -> [CategoryReview.Group] {
        review.cards(in: order).filter { exceptions?.contains($0.id) ?? true }
    }
    private var receipts = [String: Receipt]()
    private var skipped = Set<String>()
    private(set) var run = 0
    private(set) var bestRun = 0
    private var completedGroups = Set<String>()

    init(order: CategoryReview.Order) { self.order = order }

    func reviewedMerchants(in review: CategoryReview) -> Int {
        let saved = review.items.filter { $0.tier == .confirmed && receipts[$0.id]?.category == $0.category }
        return Set(saved.map { item in
            CategoryReview.groupingKey(id: item.id, merchant: item.key,
                                       abn: item.abn, order: .merchant, expense: true)
        }).count
    }

    struct ReviewTotals {
        var count = 0
        var amounts: [String: Decimal] = [:]

        init(_ items: [CategoryReview.Item], spending: Bool = false) {
            var seen = Set<String>()
            for item in items where seen.insert(item.id).inserted {
                guard let amount = Decimal(string: String(item.amount), locale: Locale(identifier: "en_US_POSIX")) else { continue }
                count += 1
                let code = item.sourceCurrency.isEmpty ? "AUD" : item.sourceCurrency
                amounts[code, default: 0] += spending ? -amount : amount
            }
        }

        func lines(using money: DisplayMoney) -> [String] {
            let currencies = amounts.isEmpty ? ["AUD"] : amounts.keys.sorted()
            return currencies.map { code in
                let amount = amounts[code, default: 0]
                guard code == "AUD" else {
                    return amount.formatted(.currency(code: code).presentation(.isoCode))
                }
                let missing = money.code != "AUD" && money.table?.ratio(money.code) == nil
                return money.text(amount) + (missing ? " · Rate unavailable" : "")
            }
        }
    }

    // Receipts are keyed by transaction, including split payments. Undo restores the prior round.
    func expenseRecap(in review: CategoryReview) -> ReviewTotals {
        ReviewTotals(review.items.filter {
            $0.tier == .confirmed && receipts[$0.id]?.category == $0.category && $0.isExpense &&
                !["Transfers", "Investments", "Income"].contains($0.category)
        }, spending: true)
    }

    var resolved: Int { receipts.count }
    var filled: Int { receipts.values.filter(\.wasMissing).count }
    var active: Bool { finished == false && (!receipts.isEmpty || !skipped.isEmpty) }

    /// Rebuild from current transactions on resume. Replaced or independently
    /// changed receipts end a round without modifying any reviewed choice.
    func matches(_ review: CategoryReview) -> Bool {
        let confirmed = review.items.filter { $0.tier == .confirmed && receipts[$0.id]?.category == $0.category }
        return confirmed.count == resolved
    }

    struct Progress {
        let completed: Int
        let remaining: Int
        let deferred: Int
        let pendingRows: Int
        let card: CategoryReview.Group?
        var total: Int { completed + remaining }
    }

    func progress(_ groups: [CategoryReview.Group]) -> Progress {
        let pending = Set(groups.map(\.id))
        let completed = completedGroups.subtracting(pending)
        let current = groups.first { !skipped.contains($0.id) }
        return Progress(completed: completed.count, remaining: groups.count,
                        deferred: skipped.intersection(pending).count,
                        pendingRows: groups.reduce(0) { $0 + $1.items.count }, card: current)
    }

    func isSkipped(_ id: String) -> Bool { skipped.contains(id) }

    mutating func skip(_ id: String) {
        skipped.insert(id)
        run = 0
    }

    mutating func revisit() { skipped.removeAll() }

    struct Reward: Equatable, Sendable {
        let count: Int
        let milestone: String?
        var message: String {
            count == 1 ? "1 transaction reviewed!" : "\(count) transactions reviewed!"
        }
    }

    mutating func record(_ saved: [CategoryReview.Item], category: String, in group: CategoryReview.Group) -> Reward {
        let new = saved.filter { receipts[$0.id] == nil }
        let before = resolved
        for row in new {
            receipts[row.id] = Receipt(group: group.id, category: category, wasMissing: row.category == "Uncategorised")
        }
        let complete = group.items.allSatisfy { receipts[$0.id] != nil }
        var milestone: String?
        if !new.isEmpty && complete {
            run += 1
            bestRun = max(bestRun, run)
            completedGroups.insert(group.id)
            let count = completedGroups.count
            if count.isMultiple(of: 10) { milestone = "\(count) groups finished" }
        }
        if resolved / 100 > before / 100 { milestone = "\(resolved / 100 * 100) transactions reviewed" }
        return Reward(count: resolved - before, milestone: milestone)
    }
}

extension DashboardEdits {
    /// Build the next archive off the main actor. The one atomic archive
    /// write commits the category, optional rule and bookmark together.
    func choosing(_ category: String, in group: CategoryReview.Group, selection: String?,
                  remember: Bool, round: ReviewRound, payload: DashboardPayload) throws
        -> (DashboardEdits, CategoryReview, ReviewRound.Reward) {
        guard group.items.allSatisfy({ $0.isExpense && ($0.tier == .manual || $0.tier == .check) }),
              !round.isSkipped(group.id) else { throw DashboardError.missingTransaction }
        var changes = self
        let next = try changes.confirm(category, group: group, order: round.order, tier: nil,
                            single: selection != nil, remember: remember, in: payload, selectedID: selection)
        let selected = group.items.filter { selection == nil || selection == $0.id }
        let reviewedIDs = Set(next.items.lazy.filter { $0.tier == .confirmed && $0.category == category }.map(\.id))
        guard !selected.isEmpty, selected.allSatisfy({ reviewedIDs.contains($0.id) }) else {
            throw DashboardError.missingTransaction
        }
        var progress = round
        let reward = progress.record(selected, category: category, in: group)
        guard reward.count == selected.count else { throw DashboardError.missingTransaction }
        changes.cardRound = progress
        return (changes, next, reward)
    }
}
