import SwiftUI

struct ReviewScreen: View {
    @ObservedObject var store: LedgerStore
    @State private var month: String?
    @Environment(\.displayMoney) private var displayMoney
    @Environment(\.dismiss) private var dismiss

    private var ledger: Ledger { store.sample ?? store.ledger }
    private var selectedMonth: String? {
        if let month, ledger.months.contains(month) { return month }
        return ledger.months.first
    }

    private let night = Color(red: 0.06, green: 0.17, blue: 0.14)
    private let mint = Color(red: 0.73, green: 0.93, blue: 0.83)
    private let surface = Color(uiColor: .secondarySystemGroupedBackground)
    private let background = Color(uiColor: .systemGroupedBackground)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let selectedMonth {
                    let review = ledger.review(month: selectedMonth)
                    monthSelector(selectedMonth)
                    summary(review)
                    if !review.incompleteAccounts.isEmpty {
                        Label("Incomplete month · " + review.incompleteAccounts.joined(separator: ", "),
                              systemImage: "exclamationmark.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    transactions(review)
                    statements
                }
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .background(background.ignoresSafeArea())
        .navigationTitle("Monthly review")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
    }

    private func monthSelector(_ value: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(monthLabel(value))
                    .font(.system(.largeTitle, design: .serif).weight(.medium))
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            if ledger.months.count > 1 {
                Menu {
                    Picker("Month", selection: Binding(get: { value }, set: { month = $0 })) {
                        ForEach(ledger.months, id: \.self) { item in
                            Text(monthLabel(item)).tag(item)
                        }
                    }
                } label: {
                    Image(systemName: "calendar")
                        .font(.title3)
                        .padding(12)
                        .background(surface, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel("Choose month")
                }
            }
        }
    }

    private func summary(_ review: MonthlyReview) -> some View {
        VStack(alignment: .leading, spacing: 19) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Money out").font(.subheadline)
                    .foregroundStyle(.white.opacity(0.82))
                Text(money(review.debitCents))
                    .font(.system(.largeTitle, design: .serif).weight(.medium))
                    .monospacedDigit()
            }
            Divider().overlay(.white.opacity(0.24))
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Money in").font(.subheadline).foregroundStyle(.white.opacity(0.82))
                    Text(money(review.creditCents)).font(.title3.weight(.semibold)).monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    Text("Accounts").font(.subheadline).foregroundStyle(.white.opacity(0.82))
                    Text(ledger.accountCount.formatted()).font(.title3.weight(.semibold))
                }
            }
            Text("Totals include transfers.")
                .font(.caption)
                .foregroundStyle(mint)
        }
        .padding(22)
        .foregroundStyle(.white)
        .background(night, in: RoundedRectangle(cornerRadius: 23))
    }

    private func transactions(_ review: MonthlyReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Transactions").font(.headline).accessibilityAddTraits(.isHeader)
            if review.transactions.isEmpty {
                Text("No transactions in this month.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(review.transactions) { entry in
                        if entry.id != review.transactions.first?.id { Divider().padding(.leading, 15) }
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.transaction.description).font(.subheadline.weight(.semibold))
                                Text("\(entry.account) · \(dayLabel(entry.transaction.date))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Text(money(entry.transaction.cents)).font(.subheadline.monospacedDigit())
                        }
                        .padding(14)
                    }
                }
                .background(surface, in: RoundedRectangle(cornerRadius: 17))
            }
        }
    }

    private var statements: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 13) {
                ForEach(ledger.statements.filter { statement in
                    guard let selectedMonth, let next = StatementDate.nextMonth(selectedMonth) else { return false }
                    return statement.end >= selectedMonth + "-01" && statement.start < next + "-01"
                }) { statement in
                    VStack(alignment: .leading, spacing: 4) {
                        Label(statement.accountLabel, systemImage: "checkmark.circle")
                            .font(.subheadline.weight(.semibold))
                        Text("\(dayLabel(statement.start)) – \(dayLabel(statement.end)) · Reconciled")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
        } label: {
            Text("Statements in this month").font(.headline)
        }
        .padding(15)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
    }

    private func money(_ cents: Int64) -> String {
        displayMoney.text(Decimal(cents) / 100)
    }

    private func monthLabel(_ value: String) -> String {
        guard let date = StatementDate.formatter("yyyy-MM-dd").date(from: value + "-01") else { return value }
        return StatementDate.formatter("MMMM yyyy").string(from: date)
    }

    private func dayLabel(_ value: String) -> String {
        guard let date = StatementDate.formatter("yyyy-MM-dd").date(from: value) else { return value }
        return StatementDate.formatter("d MMM yyyy").string(from: date)
    }
}
