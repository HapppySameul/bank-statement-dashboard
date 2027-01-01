import SwiftUI

struct CategoryReviewScreen: View {
    private var feedback = ReviewFeedback()
    let payload: DashboardPayload
    let initial: DashboardEdits
    @Binding var saving: Bool
    let onDashboard: () -> Void
    let save: (DashboardEdits, DashboardEdits) throws -> Void
    @Environment(\.displayMoney) private var displayMoney
    @State private var review: CategoryReview?
    @State private var edits = DashboardEdits()
    @State private var error: String?
    @State private var order = CategoryReview.Order.merchant
    @State private var showingQueue = false
    @State private var exceptions: Set<String>?
    @State private var openLocal = false
    @State private var showingBatch = false
    @State private var returningHome = false
    private struct CardRoute: Identifiable {
        let id = UUID()
        var filter: Set<String>? = nil
    }
    @State private var cardRoute: CardRoute?
    @State private var tier: CategoryReview.Tier?
    @State private var skipped = Set<String>()
    @State private var single = false
    @State private var remember = true
    @State private var assisted: String?
    @State private var researching = false
    @State private var status = ""
    @State private var undo: (DashboardEdits, CategoryReview)?

    var body: some View {
        NavigationStack {
            Group {
                if let review {
                    summary(review)
                } else if let error {
                    ContentUnavailableView("Review unavailable", systemImage: "exclamationmark.circle",
                                           description: Text(error))
                } else {
                    ProgressView("Checking categories…")
                }
            }
            .toolbar(.visible, for: .navigationBar)
            .navigationTitle("On-device results")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDashboard) }
            }
            .navigationDestination(isPresented: $showingQueue) {
                if let review {
                    queue(review)
                        .navigationTitle("Review categories")
                        .navigationBarBackButtonHidden(saving)
                        .toolbar {
                            ToolbarItem(placement: .primaryAction) { feedback.control }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done", action: onDashboard).disabled(saving)
                            }
                        }
                }
            }
        }
        .fullScreenCover(isPresented: $showingBatch, onDismiss: {
            if openLocal { openLocal = false; open(nil) }
            else if let exceptions {
                cardRoute = CardRoute(filter: exceptions)
                self.exceptions = nil
            }
        }) {
            if let review {
                BatchReviewScreen(payload: payload, initial: edits, review: review, manual: { exceptions = $0; openLocal = $0 == nil }) { previous, updated, refreshed in
                    guard edits == previous else { throw DashboardError.missingTransaction }
                    try save(edits, updated)
                    undo = nil
                    edits = updated
                    self.review = refreshed
                }
            }
        }
        .fullScreenCover(item: $cardRoute, onDismiss: {
            if returningHome {
                onDashboard()
            }
        }) { route in
            if let review {
                ReviewCardsScreen(payload: payload, edits: edits, review: review, order: route.filter == nil ? order : .merchant, filter: route.filter, dashboard: {
                    returningHome = true
                    cardRoute = nil
                }) { previous, updated, refreshed in
                    guard edits == previous else { throw DashboardError.missingTransaction }
                    try save(edits, updated)
                    undo = nil
                    edits = updated
                    self.review = refreshed
                }
            }
        }
        .interactiveDismissDisabled(saving)
        .task {
            guard review == nil else { return }
            edits = initial
            do {
                let loaded = try await prepare(initial)
                if let saved = initial.cardRound, saved.matches(loaded) { order = saved.order }
                review = loaded
            }
            catch { self.error = error.localizedDescription }
        }
    }

    private func prepare(_ current: DashboardEdits) async throws -> CategoryReview {
        let snapshot = payload
        return try await Task.detached(priority: .userInitiated) {
            try CategoryReview(snapshot, edits: current)
        }.value
    }

    private func summary(_ review: CategoryReview) -> some View {
        let total = review.items.count
        let counts = Dictionary(grouping: review.items, by: \.tier).mapValues(\.count)
        let pending = counts[.check, default: 0] + counts[.manual, default: 0]
        let assigned = review.items.filter { $0.category != "Uncategorised" && $0.tier != .confirmed }.count
        let groups = review.groups(by: order)
        let cardRows = groups.filter { $0.items.allSatisfy(\.isExpense) }
        let resume = edits.cardRound.map { $0.order == order && $0.active && $0.matches(review) } ?? false
        return List {
            Section {
                VStack(alignment: .leading, spacing: 9) {
                    Label("Offline categorisation", systemImage: "iphone")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Text("\(assigned) of \(total) assigned automatically")
                        .font(.title2.bold())
                    ProgressView(value: Double(total - pending), total: Double(max(1, total)))
                        .tint(.green)
                    Text("\(pending) to review · \(groups.count) \(groups.count == 1 ? "group" : "groups")")
                        .font(.subheadline)
                }.padding(.vertical, 6)
                grouping
                if cardRows.isEmpty && edits.cardRound != nil {
                    Button("Review session summary") { cardRoute = CardRoute() }
                }
                if !cardRows.isEmpty {
                    Button { cardRoute = CardRoute() } label: {
                        Label(resume ? "Resume Manual Review" : "Manual Review", systemImage: "rectangle.stack")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.07, green: 0.38, blue: 0.29))
                }
                if !cardRows.isEmpty || edits.reviewTicket != nil {
                    Button { showingBatch = true } label: {
                        Label("Start AI Review", systemImage: "sparkles")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 38)
                    }.buttonStyle(.bordered)
                    if pending > cardRows.reduce(0, { $0 + $1.items.count }) {
                        Text("Non-expense items need individual review in the list.").font(.footnote)
                    }
                }
                if pending > 0 {
                    Button { open(nil) } label: {
                        Label("List review", systemImage: "list.bullet")
                    }
                }
            }
            Section {
                if counts[.confirmed] != nil {
                    forTier(.confirmed, "Your confirmed choices", "person.crop.circle.badge.checkmark", counts)
                }
                forTier(.high, "95%+ score · Review optional", "checkmark.shield", counts)
                forTier(.check, "Confirm or change a suggestion", "list.bullet.clipboard", counts)
                forTier(.manual, "Choose yourself or use AI help", "questionmark.circle", counts)
            } footer: {
                Text("Scores measure rule strength, not accuracy. Includes all imported accounts.")
            }
        }
    }

    private func forTier(_ tier: CategoryReview.Tier, _ detail: String, _ icon: String,
                         _ counts: [CategoryReview.Tier: Int]) -> some View {
        Button { open(tier) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tier.rawValue).foregroundStyle(.primary).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(String(counts[tier, default: 0])).monospacedDigit().bold()
                Image(systemName: "chevron.right").font(.caption)
            }.padding(.vertical, 4)
        }.disabled(counts[tier] == nil)
    }

    private var grouping: some View {
        Picker("Group by", selection: $order) {
            ForEach(CategoryReview.Order.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .onChange(of: order) { _, _ in reset() }
    }

    private func open(_ choice: CategoryReview.Tier?) {
        tier = choice
        reset()
        showingQueue = true
    }

    private func reset() {
        skipped.removeAll()
        status = ""
        undo = nil
        nextGroup()
    }

    private func nextGroup() {
        assisted = nil
        single = false
        remember = true
        error = nil
    }

    private func queue(_ review: CategoryReview) -> some View {
        let groups = review.groups(by: order, tier: tier)
        let remaining = groups.filter { !skipped.contains($0.id) }
        return List {
            Section {
                grouping
                if let error { Text(error).foregroundStyle(.red) }
            }
            if let group = remaining.first {
                merchant(group, count: remaining.count)
                actions(group, review: review)
                if remaining.count > 1 || !skipped.isEmpty {
                    Button("Skip for now") {
                        feedback.advance(.skip) {
                            skipped.insert(group.id)
                            status = ""
                            nextGroup()
                        }
                    }
                }
            } else if groups.isEmpty {
                ContentUnavailableView("Review complete", systemImage: "checkmark.circle")
                Button("Back to results") { showingQueue = false }
            } else {
                Button("Revisit skipped groups (\(groups.count))") { reset() }
            }
        }
        .id(remaining.first?.first.id)
        .transition(.opacity)
        .safeAreaInset(edge: .top, spacing: 0) {
            if !status.isEmpty {
                HStack {
                    Text(status).font(.footnote.weight(.medium))
                        .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    if undo != nil { Button("Undo") { undoLast() }.disabled(saving) }
                }
                .padding(.horizontal).padding(.vertical, 8)
                .background(.thinMaterial)
            }
        }
        .disabled(saving)
        .overlay { if saving { ProgressView().padding().background(.regularMaterial, in: Capsule()) } }
    }

    private func merchant(_ group: CategoryReview.Group, count: Int) -> some View {
        let item = group.first
        return Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: item.merchant).font(.title2.bold()).textSelection(.enabled)
                Text(ReviewRound.ReviewTotals(group.items).lines(using: displayMoney).joined(separator: " · "))
                    .font(.title3.weight(.semibold).monospacedDigit())
                HStack {
                    Text("\(group.items.count) payment\(group.items.count == 1 ? "" : "s")")
                    Spacer()
                    Text(item.tier == .confirmed ? item.category : (group.suggestion ?? "Needs review"))
                        .foregroundStyle(.tint).fontWeight(.semibold)
                }.font(.subheadline)
            }.padding(.vertical, 5)
            DisclosureGroup("Payment details") {
                if let abn = item.abn { Text("ABN " + abn).textSelection(.enabled) }
                if !item.reason.isEmpty { Text(item.reason).font(.footnote).foregroundStyle(.secondary) }
                ForEach(group.items) { transaction($0) }
            }
            if !single && group.canRemember(in: order) {
                RememberExpenseToggle(group: group, order: order, remember: $remember)
            }
            if group.items.count > 1 && item.tier != .confirmed {
                Toggle("Only this transaction", isOn: $single)
                    .onChange(of: single) { _, enabled in if !enabled { assisted = nil } }
                if single { transaction(item) }
            }
        } header: {
            Text("\(tier?.rawValue ?? "Review") · \(count) \(count == 1 ? "group" : "groups") left")
        }
    }

    private func transaction(_ item: CategoryReview.Item) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(item.date)
                Spacer()
                Text(ReviewRound.ReviewTotals([item]).lines(using: displayMoney).joined()).monospacedDigit()
            }
            Text(item.description).textSelection(.enabled)
            Text(item.account + " · " + item.category).foregroundStyle(.secondary)
        }.font(.footnote)
    }

    @ViewBuilder private func actions(_ group: CategoryReview.Group, review: CategoryReview) -> some View {
        if tier != .confirmed {
            let item = group.first
            let categories = review.categories.filter { !item.isExpense || $0 != "Income" }
            let suggestion = assisted ?? (single ? item.suggestion : group.suggestion)
            let number = single ? 1 : group.items.count
            Section {
                if group.items.count > 1 && group.suggestion == nil && !single {
                    Text("Check this group for different types of spending. You can also review one transaction at a time.")
                        .font(.footnote)
                }
                if let suggestion, categories.contains(suggestion) {
                    Button("Confirm " + suggestion) { choose(suggestion, group) }
                        .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                }
                if item.isExpense {
                    Button { researching = true } label: {
                        Label("Merchant research · AI help", systemImage: "sparkles")
                    }
                    .sheet(isPresented: $researching) {
                        MerchantResearchScreen(review: review, item: item, categories: categories) { category in
                            single = true
                            remember = false
                            assisted = category
                        }
                    }
                }
            } header: {
                Text("Apply to \(number) transaction\(number == 1 ? "" : "s")")
            }
            Section("Choose to save") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                    ForEach(categories, id: \.self) { name in
                        Button(name) { choose(name, group) }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .font(.subheadline.weight(.medium))
                            .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityIdentifier("category." + name)
                    }
                }.buttonStyle(.plain)
            }
        }
    }

    private func undoLast() {
        guard let (previous, prior) = undo else { return }
        do {
            try save(edits, previous)
            edits = previous
            review = prior
            undo = nil
            reset()
        } catch { self.error = error.localizedDescription }
    }

    private func choose(_ category: String, _ group: CategoryReview.Group) {
        guard !saving else { return }
        saving = true
        let snapshot = payload
        let previous = edits
        let grouping = order
        let choice = tier
        let justOne = single
        let future = remember && !justOne && group.canRemember(in: grouping)
        Task {
            defer { saving = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    var changes = previous
                    let updated = try changes.confirm(category, group: group, order: grouping, tier: choice,
                                        single: justOne, remember: future, in: snapshot)
                    return (changes, updated)
                }.value
                try save(edits, result.0)
                if let review { undo = (previous, review) }
                edits = result.0
                feedback.advance(.confirm) {
                    review = result.1
                    nextGroup()
                }
                let count = justOne ? 1 : group.items.count
                status = "Saved \(category) for \(count) · \(group.first.merchant)"
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct RememberExpenseToggle: View {
    let group: CategoryReview.Group
    let order: CategoryReview.Order
    @Binding var remember: Bool

    var body: some View {
        let number = order == .abn ? group.first.abn : nil
        let identity = number.map { "ABN " + $0 } ?? group.first.merchant
        let accounts = Set(group.items.map(\.account)).filter { !$0.isEmpty }.sorted()
        Toggle(isOn: $remember) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Remember for future expenses").font(.subheadline.bold())
                Text(([identity] + accounts).joined(separator: " · "))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .tint(.green)
        .accessibilityIdentifier("review.remember")
    }
}
