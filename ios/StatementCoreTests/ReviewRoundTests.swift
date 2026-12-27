import Foundation
import XCTest
@testable import StatementCore

final class ReviewRoundTests: XCTestCase {
    private func sample(_ expenses: [String], cents: [Int64]? = nil) throws -> DashboardPayload {
        var ledger = Ledger()
        var balance: Int64 = 500_000
        let rows = expenses.enumerated().map { index, merchant in
            let amount = cents?[index] ?? -100
            balance += amount
            return Transaction(date: "2026-04-01", description: merchant, cents: amount, balanceCents: balance)
        }
        _ = try ledger.add(Statement(accountID: "A", accountLabel: "Test", start: "2026-04-01", end: "2026-04-30",
                                     openingCents: 500_000, closingCents: balance, transactions: rows))
        return try DashboardPayload.local(ledger)
    }

    private func restored(_ edits: DashboardEdits) throws -> DashboardEdits {
        try JSONDecoder().decode(DashboardEdits.self, from: JSONEncoder().encode(edits))
    }

    func testReceiptTotalsUndoReReviewAndCurrency() throws {
        let payload = try sample(["Amber Ridge", "Amber Ridge", "Wren Field"], cents: [-901, -302, -55])
        let initial = DashboardEdits()
        let review = try CategoryReview(payload, edits: initial)
        let round = ReviewRound(order: .merchant)
        let group = try XCTUnwrap(review.cards(in: .merchant).first)
        let id = try XCTUnwrap(group.items.first { $0.amount == -9.01 }).id
        let (saved, next, _) = try initial.choosing("Travel", in: group, selection: id,
            remember: false, round: round, payload: payload)
        let partial = try XCTUnwrap(saved.cardRound)
        XCTAssertEqual(partial.expenseRecap(in: next).amounts, ["AUD": 9.01])
        XCTAssertEqual(round.expenseRecap(in: review).count, 0)
        let (again, current, _) = try initial.choosing("Shopping", in: group, selection: nil,
            remember: false, round: round, payload: payload)
        let completed = try XCTUnwrap(again.cardRound)
        let recap = completed.expenseRecap(in: current)
        XCTAssertEqual(recap.amounts, ["AUD": 12.03])
        XCTAssertEqual(recap.count, 2)
        XCTAssertTrue(recap.lines(using: DisplayMoney(code: "JPY", table: nil))[0].contains("Rate unavailable"))
        var rows = try payload.transactionRows()
        for i in rows.indices where rows[i]["transaction_id"] as? String == id { rows[i]["currency"] = "USD" }
        rows += rows
        let mixed = try CategoryReview(rawRows: rows, names: payload.categoryNames(), edits: again)
        XCTAssertEqual(completed.expenseRecap(in: mixed).amounts, ["AUD": 3.02, "USD": 9.01])
        let (transfer, moved, _) = try initial.choosing("Transfers", in: group, selection: nil,
            remember: false, round: round, payload: payload)
        XCTAssertEqual(transfer.cardRound?.expenseRecap(in: moved).count, 0)
    }

    func testLargestPendingTotalFirstAfterSplitAndResume() throws {
        let data = try sample(["Amber Ridge", "Wren Field", "Wren Field", "Birch Hill"],
                              cents: [-900, -600, -500, -500])
        let start = DashboardEdits()
        let review = try CategoryReview(data, edits: start)
        for order in CategoryReview.Order.allCases {
            let cards = review.cards(in: order)
            XCTAssertEqual(cards.map(\.totalCents), [-1100, -900, -500])
            XCTAssertEqual(review.groups(by: order).map(\.id), cards.map(\.id))
            let group = try XCTUnwrap(cards.first)
            let payment = try XCTUnwrap(group.items.first { $0.amount == -6 })
            let (changes, _, _) = try start.choosing("Travel", in: group, selection: payment.id,
                                                    remember: false, round: ReviewRound(order: order), payload: data)
            let saved = try restored(changes)
            let pending = try CategoryReview(data, edits: saved).cards(in: order)
            XCTAssertEqual(pending.map(\.totalCents), [-900, -500, -500])
            XCTAssertEqual(pending.last?.id, group.id)
            var session = try XCTUnwrap(saved.cardRound)
            XCTAssertEqual(session.progress(pending).card?.id, pending.first?.id)
            session.skip(pending[0].id)
            XCTAssertEqual(session.progress(pending).card?.id, pending[1].id)
            session.revisit()
            XCTAssertEqual(session.progress(pending).card?.id, pending[0].id)
        }
    }

    func testABNCombinesTradingNamesBeforeRanking() throws {
        let report = try sample(["Amber Ridge", "Orchid ABN 51 824 753 556", "Wren ABN 51824753556"],
                                cents: [-900, -600, -500])
        let review = try CategoryReview(report, edits: DashboardEdits())
        XCTAssertEqual(review.cards(in: .merchant).map(\.totalCents), [-900, -600, -500])
        XCTAssertEqual(review.cards(in: .abn).map(\.totalCents), [-1100, -900])
        let group = try XCTUnwrap(review.cards(in: .abn).first)
        let (saved, latest, _) = try DashboardEdits().choosing("Shopping", in: group, selection: nil,
            remember: false, round: ReviewRound(order: .abn), payload: report)
        XCTAssertEqual(saved.cardRound?.reviewedMerchants(in: latest), 2)
        XCTAssertEqual(saved.cardRound?.reviewedMerchants(in: review), 0)
    }

    func testPartialChoiceSkipReopenAndFinish() throws {
        let data = try sample(["Amber Ridge", "Amber Ridge", "Amber Ridge", "Wren Field"])
        let start = DashboardEdits()
        let queue = try CategoryReview(data, edits: start).cards(in: .merchant)
        var round = ReviewRound(order: .merchant)
        let group = try XCTUnwrap(round.progress(queue).card)
        XCTAssertEqual(group.items.count, 3)
        let separate = group.items[1]
        let (one, review, reward) = try start.choosing("Travel", in: group, selection: separate.id,
                                                     remember: false, round: round, payload: data)
        XCTAssertEqual(reward.count, 1)
        XCTAssertEqual(review.items.first { $0.id == separate.id }?.category, "Travel")
        round = try XCTUnwrap(one.cardRound)
        XCTAssertEqual(round.reviewedMerchants(in: review), 1)
        XCTAssertEqual(round.progress(review.cards(in: .merchant)).completed, 0)
        let rest = try XCTUnwrap(round.progress(review.cards(in: .merchant)).card)
        XCTAssertEqual(rest.items.count, 2)
        XCTAssertThrowsError(try one.choosing("Health", in: group, selection: nil, remember: true, round: round, payload: data))
        let (all, later, second) = try one.choosing("Groceries", in: rest, selection: nil, remember: true,
                                                    round: round, payload: data)
        XCTAssertEqual(second.count, 2)
        round = try XCTUnwrap(all.cardRound)
        XCTAssertEqual(round.reviewedMerchants(in: later), 1)
        round.skip(try XCTUnwrap(later.cards(in: .merchant).first).id)
        var paused = all
        paused.cardRound = round
        let resumed = try restored(paused)
        let snapshot = try CategoryReview(data, edits: resumed)
        let cards = snapshot.cards(in: .merchant)
        var saved = try XCTUnwrap(resumed.cardRound)
        XCTAssertTrue(saved.matches(snapshot))
        XCTAssertEqual(saved.run, 0)
        XCTAssertEqual(saved.resolved, 3)
        XCTAssertEqual(saved.filled, 3)
        XCTAssertEqual(saved.progress(cards).completed, 1)
        XCTAssertEqual(saved.progress(cards).deferred, 1)
        XCTAssertNil(saved.progress(cards).card)
        saved.revisit()
        XCTAssertNotNil(saved.progress(cards).card)
        XCTAssertEqual(snapshot.items.first { $0.id == separate.id }?.category, "Travel")
        XCTAssertFalse(saved.matches(try CategoryReview(data, edits: start)))
        XCTAssertEqual(try restored(start), start)
    }

    func testMilestonesAndUndoNeverInflateCounts() throws {
        let names = Array(repeating: "Amber Ridge", count: 100) + (1...9).map { "Lark Store " + String($0) }
        let data = try sample(names)
        var state = DashboardEdits()
        var round = ReviewRound(order: .merchant)
        let original = try CategoryReview(data, edits: state)
        let groups = original.cards(in: .merchant)
        XCTAssertEqual(groups.count, 10)
        for (index, group) in groups.enumerated() {
            let prior = state
            let (updated, after, earned) = try state.choosing("Health", in: group, selection: nil, remember: index == 0,
                                                            round: round, payload: data)
            if index == 0 {
                XCTAssertEqual(earned.milestone, "100 transactions reviewed")
                XCTAssertEqual(prior, DashboardEdits())
                let retry = try prior.choosing("Health", in: group, selection: nil, remember: true, round: round, payload: data)
                XCTAssertEqual(retry.0, updated)
                XCTAssertThrowsError(try updated.choosing("Health", in: group, selection: nil, remember: false,
                                                           round: round, payload: data))
            }
            state = updated
            round = try XCTUnwrap(updated.cardRound)
            XCTAssertEqual(round.resolved, 100 + index)
            XCTAssertEqual(round.progress(after.cards(in: .merchant)).completed, index + 1)
            XCTAssertEqual(earned.count, group.items.count)
            if index == 9 { XCTAssertEqual(earned.milestone, "10 groups finished") }
        }
        XCTAssertEqual(round.run, 10)
        XCTAssertEqual(round.bestRun, 10)
        XCTAssertEqual(try CategoryReview(data, edits: state).items.map(\.amount), original.items.map(\.amount))
        XCTAssertEqual(round.progress([]).remaining, 0)
    }

    func testProtectedRowsAndSuggestions() throws {
        let data = try sample(["Cafe Wren", "Wren Office", "Card repayment", "Credit card payment", "Transfer to own account"])
        let review = try CategoryReview(data, edits: DashboardEdits())
        let groups = review.cards(in: .merchant)
        XCTAssertTrue(groups.flatMap(\.items).allSatisfy { $0.kind == "expense" && $0.tier != .high })
        let cafe = try XCTUnwrap(groups.first { $0.first.suggestion != nil })
        let names = review.choices(for: cafe.items)
        XCTAssertEqual(names.first, cafe.first.suggestion)
        XCTAssertTrue(names.count >= 6)
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertFalse(names.contains("Income"))
        XCTAssertEqual(review.choices(for: cafe.items, assisted: "Made up"), names)
        let protected = try XCTUnwrap(review.groups(by: .merchant, tier: .high).first { !$0.first.isExpense })
        XCTAssertThrowsError(try DashboardEdits().choosing("Health", in: protected, selection: nil, remember: true,
                                                          round: .init(order: .merchant), payload: data))
    }

    func testMixedBusinessNumbersAndOptInAreIndependent() throws {
        let report = try sample(["Orchid ABN 51 824 753 556", "Wren ABN 51824753556", "Wren", "Wren"])
        let history = DashboardEdits()
        let review = try CategoryReview(report, edits: history)
        let group = try XCTUnwrap(review.cards(in: .abn).first { $0.first.abn != nil })
        let (new, after, reward) = try history.choosing("Health", in: group, selection: nil, remember: true,
                                                       round: .init(order: .abn), payload: report)
        XCTAssertEqual(reward.count, 2)
        XCTAssertEqual(after.cards(in: .abn).count, 1)
        var later = try XCTUnwrap(report.transactionRows().first)
        later["transaction_id"] = "new"
        later["edit_id"] = "new"
        XCTAssertEqual(new.applying(to: later)["category"] as? String, "Health")
        XCTAssertEqual(history.applying(to: later)["category"] as? String, "Uncategorised")
        let (once, _, _) = try history.choosing("Gifts", in: group, selection: nil, remember: false,
                                                round: .init(order: .abn), payload: report)
        XCTAssertEqual(once.applying(to: later)["category"] as? String, "Uncategorised")
    }
}
