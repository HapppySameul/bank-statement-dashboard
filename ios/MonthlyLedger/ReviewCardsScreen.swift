import SwiftUI

struct ReviewCardsScreen: View {
    private var feedback = ReviewFeedback()
    let dashboard: () -> Void
    let payload: DashboardPayload
    let save: (DashboardEdits, DashboardEdits, CategoryReview) throws -> Void

    @Environment(\.displayMoney) private var displayMoney
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size
    @AccessibilityFocusState private var focused: Bool
    @State private var edits: DashboardEdits
    @State private var review: CategoryReview
    @State private var round: ReviewRound
    @State private var groups: [CategoryReview.Group]
    @State private var previous: (DashboardEdits, CategoryReview, ReviewRound, Bool)?
    @State private var selectedID: String?
    @State private var remember = true
    @EnvironmentObject private var advice: ReviewAdviceStore
    @State private var panel: Panel?
    @State private var message: String?
    @State private var saving = false
    @State private var reward: ReviewRound.Reward?
    @State private var finished = false
    @State private var uncelebrated = false
    @State private var pulse = 0

    @State private var reversing = false
    @State private var celebration = 0
    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.34) }

    private enum Panel: String, Identifiable {
        case inspect, more
        var id: Self { self }
    }

    init(payload: DashboardPayload, edits: DashboardEdits, review: CategoryReview, order: CategoryReview.Order, filter: Set<String>? = nil,
         dashboard: @escaping () -> Void, save: @escaping (DashboardEdits, DashboardEdits, CategoryReview) throws -> Void) {
        self.dashboard = dashboard
        self.payload = payload
        self.save = save
        _edits = State(initialValue: edits)
        _review = State(initialValue: review)
        var fresh = ReviewRound(order: order)
        fresh.exceptions = filter
        if let saved = edits.cardRound, saved.finished != nil, saved.order == order,
           saved.exceptions == filter, saved.matches(review),
           saved.active || fresh.cards(in: review).isEmpty {
            fresh = saved
        }
        _groups = State(initialValue: fresh.cards(in: review))
        _round = State(initialValue: fresh)
        _finished = State(initialValue: fresh.finished == true)
    }

    private var night: Color { Color(red: 0.045, green: 0.19, blue: 0.16) }
    private var mint: Color { Color(red: 0.72, green: 0.95, blue: 0.81) }

    var body: some View {
        let progress = round.progress(groups)
        return NavigationStack {
            Group {
                if let card = progress.card, !finished {
                    deck(card, progress).transition(.opacity)
                } else {
                    results(progress).transition(reduceMotion ? .identity : .scale(scale: 0.96).combined(with: .opacity))
                }
            }
            .navigationTitle("Review cards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Back to results", systemImage: "chevron.left") }
                        .disabled(saving)
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    feedback.control
                    if !finished && (progress.card != nil || uncelebrated) {
                        Button("Finish Review") {
                            guard !saving, !finished else { return }
                            var closed = round
                            closed.finished = true
                            var updated = edits
                            updated.cardRound = closed
                            do {
                                try save(edits, updated, review)
                                edits = updated
                                round = closed
                                feedback.advance(.finish) {
                                    celebration += 1
                                    previous?.3 = false
                                    uncelebrated = false
                                    finished = true
                                }
                            } catch { message = error.localizedDescription }
                        }.disabled(saving)
                    }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .alert("Couldn’t save this choice", isPresented: Binding(get: { message != nil }, set: {
                if !$0 { message = nil }
            })) { Button("OK") { message = nil } } message: { Text(message ?? "") }
        }
        .interactiveDismissDisabled(saving)
        .sensoryFeedback(.impact(weight: .light), trigger: pulse) { _, _ in
            reward?.milestone == nil && !groups.isEmpty
        }
        .sensoryFeedback(.success, trigger: celebration)
    }

    private func deck(_ group: CategoryReview.Group, _ progress: ReviewRound.Progress) -> some View {
        let selected = group.items.first { $0.id == selectedID }
        let rows = selected.map { [$0] } ?? group.items
        let suggestion = advice.cache.highlight(rows, categories: review.categories)
        let choices = review.choices(for: rows, assisted: suggestion)
        let columns = size.isAccessibilitySize || size >= .xxLarge ? 1 : 2
        return VStack(spacing: 0) {
            progressBar(progress)
            ScrollView {
                VStack(spacing: 15) {
                    merchant(group, rows: rows)
                    if selected == nil && group.canRemember(in: round.order) {
                        RememberExpenseToggle(group: group, order: round.order, remember: $remember)
                            .padding(13)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    }
                    VStack(spacing: 9) {
                        HStack {
                            Text(selected != nil ? "Choose for 1 payment" : "Choose for \(rows.count) payment\(rows.count == 1 ? "" : "s")")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if let suggestion {
                                Label(suggestion, systemImage: "sparkles").font(.subheadline.bold())
                                    .foregroundStyle(.tint).accessibilityIdentifier("card.suggestion")
                            }
                        }
                        if group.items.count > 1 && group.suggestion == nil && selected == nil {
                            Text("Mixed or missing suggestions. Check the payments or split the group.")
                                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                            ForEach(choices.prefix(6), id: \.self) { category in
                                CategoryTile(name: category, proposed: category == suggestion,
                                             assisted: false) {
                                    choose(category, group, itemID: selected?.id)
                                }
                            }
                        }
                        Button { panel = .more } label: {
                            Label("More categories", systemImage: "plus.circle")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                }.padding(.horizontal, 19).padding(.vertical, 9)
            }
            .id(group.items.map(\.id))
            .transition(reduceMotion ? .identity : .push(from: reversing ? .leading : .trailing))
            .scrollIndicators(.hidden)
            HStack {
                undoControl()
                Spacer()
                Button {
                    var next = round
                    next.skip(group.id)
                    bookmark(next, skipping: true)
                } label: {
                    Label("Skip for now", systemImage: "arrow.right").labelStyle(.titleAndIcon)
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("review.skip")
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 22).padding(.top, 4)
            .background(.regularMaterial)
        }
        .disabled(saving)
        .tint(Color(uiColor: .label))
        .sheet(item: $panel) { sheet in
            switch sheet {
            case .inspect:
                PaymentPreview(group: group, selection: Binding(get: { selectedID }, set: {
                    selectedID = $0
                }))
            case .more:
                CategoryPickerSheet(choices: choices) { name in
                    panel = nil
                    choose(name, group, itemID: selected?.id)
                }
            }
        }
    }

    private func progressBar(_ progress: ReviewRound.Progress) -> some View {
        VStack(spacing: 9) {
            HStack {
                Text("\(progress.completed) of \(progress.total) groups").monospacedDigit()
                Spacer()
                Label("\(round.run) in a row", systemImage: "bolt.fill")
                    .foregroundStyle(Color.orange)
                    .accessibilityLabel("\(round.run) consecutive groups")
            }
            .font(.subheadline.bold())
            .contentTransition(reduceMotion ? .identity : .numericText())
            ProgressView(value: Double(progress.completed), total: Double(max(1, progress.total)))
                .tint(Color(red: 0.11, green: 0.58, blue: 0.43))
                .accessibilityLabel("Group progress")
        }.padding(.horizontal, 22).padding(.vertical, 11)
    }

    private func merchant(_ group: CategoryReview.Group, rows: [CategoryReview.Item]) -> some View {
        let first = rows[0]
        let amount = ReviewRound.ReviewTotals(rows, spending: true).lines(using: displayMoney).joined(separator: " · ")
        let calendar = Calendar(identifier: .gregorian)
        let dates = [rows.last?.date, first.date].compactMap { day -> Date? in
            guard let day else { return nil }
            let parts = day.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return nil }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        }
        let period = dates.count == 2 ? dates[0].formatted(.dateTime.day().month(.abbreviated).year()) : first.date
        let range = dates.count == 2 && dates[0] != dates[1]
            ? (dates[0]..<dates[1]).formatted(.interval.day().month(.abbreviated).year())
            : period
        let mixed = Set(rows.map(\.key)).count > 1
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "storefront.fill").font(.title2)
                    .frame(width: 44, height: 44).background(mint, in: Circle()).foregroundStyle(night)
                    .accessibilityHidden(true)
                Spacer()
                if let reward {
                    VStack(alignment: .trailing, spacing: 3) {
                        Label(reward.message, systemImage: reward.milestone == nil ? "checkmark.circle.fill" : "sparkles")
                            .font(.subheadline.bold()).multilineTextAlignment(.trailing)
                        if let milestone = reward.milestone {
                            Text(milestone).font(.caption.bold())
                        }
                    }
                    .foregroundStyle(mint)
                    .accessibilityHidden(true)
                    .transition(reduceMotion ? .identity : .scale(scale: 0.88).combined(with: .opacity))
                } else {
                    Text(selectedID == nil ? (round.order == .abn && first.abn != nil ? "ABN" : "MERCHANT") : "SINGLE PAYMENT")
                        .font(.caption2.bold()).tracking(1.6).foregroundStyle(mint)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(first.merchant)
                    .font(.system(.largeTitle, design: .serif).weight(.semibold))
                    .lineLimit(3).minimumScaleFactor(0.8)
                if mixed { Text("Multiple trading names").font(.footnote.bold()) }
                if let number = first.abn { Text("ABN " + number).font(.footnote) }
                Text("\(rows.count) transaction\(rows.count == 1 ? "" : "s") · " + amount)
                    .font(.headline.monospacedDigit())
                Text(range).font(.footnote).foregroundStyle(mint)
            }
            .accessibilityElement(children: .combine)
            .accessibilityFocused($focused)
            Divider().overlay(.white.opacity(0.24))
            Button { panel = .inspect } label: {
                HStack {
                    Label(group.items.count > 1 ? "Preview & split" : "View transaction", systemImage: "list.bullet.rectangle")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold())
                }.frame(minHeight: 34).font(.subheadline.weight(.medium)).contentShape(Rectangle())
            }.accessibilityIdentifier("review.preview")
        }
        .padding(.horizontal, 22).padding(.top, 19).padding(.bottom, 10)
        .foregroundStyle(.white)
        .background {
            RoundedRectangle(cornerRadius: 26)
                .fill(LinearGradient(colors: [Color(red: 0.07, green: 0.30, blue: 0.23), night],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(alignment: .topTrailing) {
                    ZStack {
                        ForEach(0..<6) { index in
                            Circle().stroke(mint.opacity(0.11), lineWidth: 1)
                                .frame(width: CGFloat(114 + index * 20), height: CGFloat(114 + index * 20))
                        }
                    }.frame(width: 60, height: 24).offset(x: -29, y: -14).accessibilityHidden(true)
                }.clipShape(RoundedRectangle(cornerRadius: 26))
        }
        .background(mint, in: RoundedRectangle(cornerRadius: 26).inset(by: 3).offset(y: 8))
        .shadow(color: night.opacity(0.14), radius: 8, y: 5)

    }
}

private extension ReviewCardsScreen {
    func undoControl(expanded: Bool = false) -> some View {
        Button { undoLast() } label: {
            Label("Undo", systemImage: "arrow.uturn.backward").frame(maxWidth: expanded ? .infinity : nil, minHeight: 44)
        }.disabled(previous == nil || saving).accessibilityIdentifier("review.undo")
    }

    func results(_ progress: ReviewRound.Progress) -> some View {
        let recap = round.expenseRecap(in: review)
        let merchants = round.reviewedMerchants(in: review)
        let reviewed = review.items.filter { $0.isExpense && $0.tier == .confirmed &&
            !["Transfers", "Investments", "Income"].contains($0.category) }
        let cumulative = ReviewRound.ReviewTotals(reviewed, spending: true)
        let unique = Set(reviewed.map { CategoryReview.groupingKey(id: $0.id, merchant: $0.key,
            abn: $0.abn, order: .merchant, expense: true) }).count
        let allPending = review.items.filter { $0.tier == .manual || $0.tier == .check }.count
        return ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: round.resolved > 0 ? "checkmark.seal.fill" : "rectangle.stack")
                        .font(.title2).foregroundStyle(.tint)
                        .symbolEffect(.bounce, value: reduceMotion ? 0 : celebration)
                        .accessibilityHidden(true)
                    Text(progress.remaining == 0 ? "All cards reviewed" : finished ? "Session finished" : "Session paused")
                        .font(.system(.title, design: .serif, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($focused)
                }
                VStack(spacing: 6) {
                    Text(recap.count, format: .number)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    Text("Expenses reviewed this session").font(.subheadline)
                    ForEach(recap.lines(using: displayMoney), id: \.self) { amount in
                        Text(amount).font(.title2.bold().monospacedDigit()).foregroundStyle(mint)
                    }
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(.white).padding(12).frame(maxWidth: .infinity)
                .background(night, in: RoundedRectangle(cornerRadius: 22))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("session.total")
                Button(action: dashboard) {
                    Label("Back to Dashboard", systemImage: "house.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.borderedProminent).tint(night)
                if let milestone = reward?.milestone {
                    Label(milestone, systemImage: "sparkles").font(.headline)
                }
                VStack(spacing: 10) {
                    statistic("Merchants reviewed", merchants)
                    statistic("Transactions reviewed", round.resolved)
                    Divider()
                    Text("All reviewed expenses · \(unique) merchants · \(cumulative.count) transactions")
                        .font(.subheadline.weight(.medium))
                    Text(cumulative.lines(using: displayMoney).joined(separator: " · "))
                        .font(.headline.monospacedDigit()).accessibilityIdentifier("cumulative.total")
                    Divider()
                    statistic("Uncertain transactions left", allPending)
                }
                .padding(12).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
                if allPending > progress.pendingRows && round.exceptions == nil {
                    Text("\(allPending - progress.pendingRows) transactions need individual review in the list.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if progress.remaining > 0 && finished {
                    Button {
                        var fresh = ReviewRound(order: round.order)
                        fresh.exceptions = round.exceptions
                        bookmark(fresh)
                        if round.finished == false { previous = nil; uncelebrated = false }
                    } label: {
                        Label("Start next session", systemImage: "play.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered).tint(.primary)
                } else if progress.deferred > 0 {
                    Button {
                        var next = round
                        next.revisit()
                        bookmark(next)
                    } label: {
                        Label("Revisit skipped groups (\(progress.deferred))", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered)
                }
                undoControl(expanded: true).buttonStyle(.bordered).tint(.primary)
            }
            .padding(16).frame(maxWidth: 570).frame(maxWidth: .infinity)
        }
        .disabled(saving)
    }

    func statistic(_ label: String, _ number: Int) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(number, format: .number).font(.headline.monospacedDigit())
        }.accessibilityElement(children: .combine)
    }

    func bookmark(_ updated: ReviewRound, skipping: Bool = false) {
        guard !saving else { return }
        do {
            var next = edits
            next.cardRound = updated
            try save(edits, next, review)
            edits = next
            reversing = false
            if skipping {
                feedback.advance(.skip) {
                    round = updated
                    clearCard()
                }
            } else {
                round = updated
                clearCard()
            }
        } catch { message = error.localizedDescription }
    }

    func clearCard() {
        remember = true
        selectedID = nil
        finished = false
        reward = nil
        focused = true
    }

    func undoLast() {
        guard let (prior, oldReview, session, pendingReward) = previous, !saving else { return }
        do {
            try save(edits, prior, oldReview)
            edits = prior
            reversing = true
            review = oldReview
            withAnimation(motion) {
                round = session
                groups = session.cards(in: oldReview)
                uncelebrated = pendingReward
                previous = nil
                clearCard()
            }
        } catch { message = error.localizedDescription }
    }

    func choose(_ label: String, _ group: CategoryReview.Group, itemID: String?) {
        guard !saving, group.first.id == round.progress(groups).card?.first.id else { return }
        saving = true
        let snapshot = payload
        let prior = edits
        let session = round
        let future = remember && itemID == nil && group.canRemember(in: session.order)
        Task {
            defer { saving = false }
            do {
                let (next, latest, earned) = try await Task.detached(priority: .userInitiated) {
                    try prior.choosing(label, in: group, selection: itemID, remember: future, round: session, payload: snapshot)
                }.value
                guard let updated = next.cardRound else { throw DashboardError.missingTransaction }
                try save(prior, next, latest)
                previous = (prior, review, session, uncelebrated)
                edits = next
                reversing = false
                review = latest
                let nextCards = session.cards(in: latest)
                let complete = nextCards.isEmpty
                feedback.advance(earned.milestone != nil ? .milestone : .confirm) {
                    round = updated
                    groups = nextCards
                    clearCard()
                    reward = earned
                    uncelebrated = true
                    if !complete && earned.milestone != nil { celebration += 1 }
                    pulse += 1
                }
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

private struct CategoryTile: View {
    let name: String
    let proposed: Bool
    let assisted: Bool
    let choose: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var icon: (String, Color) {
        switch name {
        case "Groceries": ("basket.fill", .green)
        case "Dining & Takeaway": ("fork.knife", .orange)
        case "Transport": ("tram.fill", .blue)
        case "Cafes & Drinks": ("cup.and.saucer.fill", .brown)
        case "Shopping", "General Retail": ("bag.fill", .purple)
        case "Health": ("cross.case.fill", .pink)
        case "Entertainment": ("ticket.fill", .indigo)
        case "Travel": ("airplane", .cyan)
        case "Utilities": ("bolt.fill", .orange)
        case "Housing & Rent": ("house.fill", .teal)
        case "Education": ("graduationcap.fill", .blue)
        case "Insurance": ("shield.fill", .indigo)
        case "Transfers": ("arrow.left.arrow.right", .teal)
        case "Cash & ATM": ("banknote.fill", .green)
        case "Gifts": ("gift.fill", .pink)
        case "Subscriptions": ("repeat", .cyan)
        case "Investments": ("chart.line.uptrend.xyaxis", .teal)
        case "Government & Fees": ("building.columns.fill", .gray)
        default: ("tag.fill", .teal)
        }
    }

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 9) {
                Image(systemName: icon.0)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(icon.1)
                    .frame(width: 36, height: 36)
                    .background(icon.1.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    if proposed {
                        Text(assisted ? "AI suggestion" : "Suggested")
                            .font(.caption2.bold()).foregroundStyle(scheme == .dark ? Color.mint : Color(red: 0.03, green: 0.39, blue: 0.27))
                    }
                    Text(name).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 65)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(proposed ? Color.mint : Color.secondary.opacity(0.13),
                                                               lineWidth: proposed ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(CategoryPress())
        .accessibilityLabel(name + (proposed ? (assisted ? ", AI suggestion" : ", suggested") : ""))
        .accessibilityHint("Saves the displayed selection and advances.")
        .accessibilityIdentifier("card.category." + name)
    }
}

private struct CategoryPickerSheet: View {
    let choices: [String]
    let choose: (String) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(choices.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { name in
                Button(name) { choose(name) }.accessibilityIdentifier("all.category." + name)
            }
            .navigationTitle("More categories")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Find a category")
            .toolbar { Button("Cancel") { dismiss() } }
        }
    }
}

private struct PaymentPreview: View {
    @Environment(\.displayMoney) private var displayMoney
    let group: CategoryReview.Group
    @Binding var selection: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                if group.items.count > 1 {
                    Button("Use the whole group (\(group.items.count))") {
                        selection = nil
                        dismiss()
                    }
                }
                ForEach(group.items) { item in
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.description).font(.headline).textSelection(.enabled)
                            Text(item.date + " · " + item.account)
                            Text(ReviewRound.ReviewTotals([item]).lines(using: displayMoney).joined()).monospacedDigit()
                            Text(item.reason).font(.footnote).foregroundStyle(.secondary)
                            if let suggested = item.suggestion {
                                Text("Suggested: " + suggested).font(.footnote.bold())
                            }
                        }
                        if group.items.count > 1 {
                            Button("Choose just this payment") {
                                selection = item.id
                                dismiss()
                            }.accessibilityIdentifier("review.one." + item.id)
                        }
                    }
                }
            }
            .navigationTitle("Transactions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Close") { dismiss() } }
        }
    }
}

private struct CategoryPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .smooth(duration: 0.14), value: configuration.isPressed)
    }
}
