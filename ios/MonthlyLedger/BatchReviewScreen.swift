import SwiftUI

final class ReviewAdviceStore: ObservableObject {
    private var file: URL?
    @Published var cache = MerchantAdvice() { didSet { persist() } }

    private func persist() {
        guard let file else { return }
        try? JSONEncoder().encode(cache).write(to: file, options: [.atomic, .completeFileProtection])
    }
    private var previous: MerchantSession?
    func resume(_ session: MerchantSession) -> MerchantSession {
        var current = session
        current.resume(from: previous)
        previous = current
        return current
    }
    func reset(scope: String? = nil) {
        file = nil
        previous = nil
        cache = MerchantAdvice()
        guard let scope else { return } // Sample reviews stay in memory.
        let url = URL.cachesDirectory.appendingPathComponent("review-advice-v1-" + scope)
        if let data = try? Data(contentsOf: url),
           let snapshot = try? JSONDecoder().decode(MerchantAdvice.self, from: data) {
            cache = snapshot
        }
        file = url
    }
}

struct BatchReviewScreen: View {
    @EnvironmentObject private var advice: ReviewAdviceStore
    let manual: (Set<String>?) -> Void
    @State private var deselected = Set<UUID>()
    @State private var showingLabels = false
    @State private var checkedLabels = false
    @State private var changed = false
    @State private var plan: AutomaticReview?
    @State private var activated = false
    @State private var originalAdvice: MerchantAdvice?
    @State private var payments = [String: String]()
    @State private var byID = [UUID: CategoryReview.Group]()
    @State private var afterSave: CategoryReview?
    let payload: DashboardPayload
    @State private var initial: DashboardEdits
    @State private var review: CategoryReview
    let save: (DashboardEdits, DashboardEdits, CategoryReview) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var session: MerchantSession
    @State private var received = [MerchantAnswer]()
    @State private var batch: MerchantBatch?
    @State private var prompt = ""
    @State private var reply = ""
    @State private var answers = [MerchantAnswer]()
    @State private var choices = [UUID: String]()
    @State private var rejected = Set<UUID>()
    @State private var saved: DashboardEdits?
    @State private var message: String?
    @State private var busy = false
    @State private var inspecting = false
    @State private var copied = false
    private let provider: any MerchantReviewProvider = CodexExchange()

    init(payload: DashboardPayload, initial: DashboardEdits, review: CategoryReview, manual: @escaping (Set<String>?) -> Void,
         save: @escaping (DashboardEdits, DashboardEdits, CategoryReview) throws -> Void) {
        self.manual = manual
        self.payload = payload
        _initial = State(initialValue: initial)
        _review = State(initialValue: review)
        self.save = save
        _session = State(initialValue: MerchantSession(review))
    }

    var body: some View {
        NavigationStack {
            List {
                if changed {
                    Text("The payments have changed. Old replies can no longer be applied.")
                    Button("Undo unchanged automatic labels") { closeOperation(undo: true) }
                    Button("Keep labels and close operation") { closeOperation(undo: false) }
                } else if let plan {
                    automatic(plan)
                } else if let saved {
                    Section {
                        Label("Saved \(selectedGroups) groups", systemImage: "checkmark.circle.fill")
                        Text("\(selectedPayments) payments applied · \(afterSave?.groups(by: .merchant).count ?? 0) groups still pending")
                        if let fresh = afterSave, !fresh.groups(by: .merchant).isEmpty {
                            Button("Continue with remaining groups") {
                                initial = saved
                                review = fresh
                                self.saved = nil
                                prepare(MerchantSession(fresh))
                            }
                            Text("Continue starts a new undo step. Existing suggestions stay available.").font(.caption)
                        }
                        Button("Undo batch") {
                            do {
                                try save(saved, initial, review)
                                self.saved = nil
                            } catch { message = error.localizedDescription }
                        }
                    }
                } else if let batch {
                    if answers.isEmpty { exchange(batch) }
                    else { preview(batch) }
                } else { ProgressView("Preparing all groups…") }
            }
            // Each step starts at its header, even after scrolling a long request or preview.
            .id(plan.map { activated ? "active-\($0.request.businesses.count)" : "start" } ?? (saved != nil ? "receipt" : answers.isEmpty ? "exchange" : "preview"))
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                guard batch == nil, plan == nil else { return }
                if let ticket = initial.reviewTicket {
                    do {
                        let before = try initial.undoReview(in: payload)
                        let original = try CategoryReview(payload, edits: before)
                        let restored = try ticket.resume(in: original)
                        prompt = try restored.request.compactPrompt()
                        saved = initial
                        initial = before
                        review = original
                        session = restored.session
                        plan = restored
                        activated = true
                    } catch { changed = true }
                    return
                }
                let current = advice.resume(MerchantSession(review, automatic: true))
                session = current
                plan = AutomaticReview(current, cache: advice.cache)
            }
            .navigationTitle("AI-assisted Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showingLabels) {
                NavigationStack {
                    let labels = plan?.labels ?? []
                    List {
                        Text("Keep only public trading names. Switch off personal or ambiguous labels. Nothing leaves this device until you copy and share.")
                        ForEach(labels, id: \.id) { entry in
                            Toggle(isOn: Binding(get: { !deselected.contains(entry.id) }, set: {
                                if $0 { deselected.remove(entry.id) } else { deselected.insert(entry.id) }
                            })) { Text(verbatim: entry.name + (entry.abn.map { " · ABN " + $0 } ?? "")) }
                        }
                    }
                    .navigationTitle("Check public labels")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { checkedLabels = true; showingLabels = false } }
                }
            }
            .disabled(busy)
            .overlay { if busy { ProgressView("Saving…").padding().background(.regularMaterial) } }
            .alert("Review stopped", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            } message: { Text(message ?? "") }
        }
    }

    private var selectedPayments: Int {
        payments.count + choices.keys.reduce(0) { $0 + (byID[$1]?.items.count ?? 0) }
    }

    private var selectedGroups: Int {
        choices.count + byID.values.filter { group in group.items.contains { payments[$0.id] != nil } }.count
    }

    private func prepare(_ proposed: MerchantSession) {
        let next = advice.resume(proposed)
        session = next
        let all = next.makeBatch(resuming: true)
        byID = Dictionary(uniqueKeysWithValues: next.groups.map { (next.ids[$0.id]!, $0) })
        batch = all
        choices = [:]
        payments = [:]
        received = advice.cache.restored(in: next)
        rejected = Set(byID.compactMap { advice.cache.declined($0.value) ? $0.key : nil })
        answers = received
        reply = ""
        copied = false
        inspecting = false
        do { prompt = try provider.request(all.remaining(after: received)) }
        catch { message = error.localizedDescription }
    }

    @ViewBuilder private var localGroups: some View {
        if !session.excluded.isEmpty {
            DisclosureGroup("Kept local · \(session.excluded.count) groups") {
                ForEach(session.excluded) { entry in
                    VStack(alignment: .leading) {
                        Text(verbatim: entry.group.first.merchant)
                        Text(entry.reason).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Button("Open list review") { manual(nil); dismiss() }
        }
    }

    @ViewBuilder private func exchange(_ batch: MerchantBatch) -> some View {
        let total = batch.businesses.count
        Section("All pending groups") {
            Text("\(total) ready · \(session.pendingCount - total) kept local")
                .font(.headline).accessibilityIdentifier("batch.count")
            Text("\(total - received.count) to request · \(received.count) already answered · \(prompt.utf8.count) bytes").font(.footnote)
            localGroups
        }
        if total > 0 {
            Section("1 · Check and copy") {
                Text("Only recognized public names, validated ABNs, random IDs and standard categories are included. Paste into a separate Codex task using your quota. Return here on the same dashboard to finish.")
                Button("Inspect exact prompt") { inspecting.toggle() }
                if inspecting {
                    Text(verbatim: prompt).font(.caption).accessibilityIdentifier("batch.prompt")
                }
                Button(copied ? "Copied · Copy again" : "Confirm and copy to clipboard") {
                    UIPasteboard.general.setItems([["public.utf8-plain-text": prompt]], options: [.localOnly: true])
                    copied = true
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("batch.copy")
            }
            Section("2 · Import Codex results") {
                if !received.isEmpty {
                    ProgressView(value: Double(received.count), total: Double(total))
                    Text("\(received.count) of \(total) received. Copy the remaining request above or review now.")
                    Button("Review received results") { answers = received }
                }
                Text("Paste the entire AI reply, including any commentary.").font(.footnote)
                PasteButton(payloadType: String.self) { values in
                    if let text = values.first { reply = text }
                }.buttonBorderShape(.capsule)
                TextEditor(text: $reply).frame(height: 110).font(.caption.monospaced())
                    .keyboardType(.asciiCapable).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .accessibilityLabel("Paste AI reply")
                Button("Validate and preview") {
                    do {
                        let done = Set(received.map(\.id))
                        var remaining = MerchantBatch(batch: batch.batch, categories: batch.categories,
                            businesses: batch.businesses.filter { !done.contains($0.id) })
                        let next = try provider.validate(reply, for: remaining)
                        let added = Set(next.map(\.id))
                        remaining = MerchantBatch(batch: batch.batch, categories: batch.categories,
                            businesses: remaining.businesses.filter { !added.contains($0.id) })
                        prompt = try provider.request(remaining)
                        advice.cache.record(next, session: session)
                        received += next
                        copied = false
                        reply = ""
                        inspecting = false
                        answers = received
                    } catch { message = error.localizedDescription }
                }.disabled(reply.isEmpty)
            }
        } else {
            Text("No recognized public businesses to share. Return to Manual Review.")
        }
    }

    private func preview(_ batch: MerchantBatch) -> some View {
        Group {
            Section("Step 3 · Check suggestions") {
                if answers.count < batch.businesses.count {
                    Button("Copy or import \(batch.businesses.count - answers.count) remaining") { answers = [] }
                }
                let eligible = answers.filter { $0.bulkEligible && byID[$0.id]?.items.count == 1 && !rejected.contains($0.id) }.count
                ProgressView(value: Double(answers.count), total: Double(batch.businesses.count))
                Text("\(answers.count) of \(batch.businesses.count) groups answered · \(eligible) bulk eligible · \(answers.count - eligible) held")
                    .accessibilityIdentifier("batch.coverage")
                Text("\(batch.businesses.count - answers.count) unanswered · \(session.excluded.count) kept local")
                Text("\(selectedGroups) groups selected · \(selectedPayments) payments · \(rejected.count) rejected")
                Text("Nothing applied yet. Confirm only after checking the list.").font(.footnote)
                if answers.contains(where: { $0.omitted > 0 }) {
                    Text("Some sources were unusable. Affected suggestions need individual review.").font(.callout.bold())
                }
                Text("Check sources independently. Only high-confidence, sourced single payments qualify for bulk selection. Use Manual Review to split groups. No future rules will be saved.").font(.footnote)
                Button("Select eligible singles") {
                    for answer in answers where answer.bulkEligible && !rejected.contains(answer.id) &&
                        choices[answer.id] == nil && group(answer.id)?.items.count == 1 && payments[group(answer.id)!.first.id] == nil {
                        choices[answer.id] = answer.category
                    }
                }.disabled(eligible == 0)
                Button("Confirm \(selectedGroups) groups") { commit() }.disabled(selectedGroups == 0)
                localGroups
            }
            ForEach(answers) { answer in
                if let group = group(answer.id) {
                    Section {
                        Text(verbatim: group.first.merchant).font(.headline)
                        if let abn = group.first.abn { Text("ABN " + abn).font(.caption) }
                        if rejected.contains(answer.id) { Text("Rejected").font(.caption.bold()) }
                        else if let reason = answer.holdReason(payments: group.items.count) {
                            Text("Held · " + reason).font(.subheadline.bold())
                        } else { Text("Eligible · 1 payment").font(.caption) }
                        Text("\(answer.category) · \(answer.confidence.rawValue) confidence")
                        Text(verbatim: answer.explanation).font(.callout)
                        if answer.omitted > 0 {
                            Label("Removed \(answer.omitted) unusable source(s). Confidence set to low. Check manually.", systemImage: "exclamationmark.triangle")
                                .font(.callout)
                        }
                        ForEach(Array(answer.sources.enumerated()), id: \.offset) { _, link in
                            Text(verbatim: link).font(.caption).textSelection(.enabled)
                        }
                        DisclosureGroup("Review \(group.items.count) payments individually") {
                            ForEach(group.items) { item in
                                Text(verbatim: item.date + " · " + item.account + " · " + item.description).font(.caption)
                                Menu(payments[item.id] ?? "Choose for this payment") {
                                    Button("Remove choice") { payments[item.id] = nil }
                                    ForEach(batch.categories, id: \.self) { label in
                                        Button(label) {
                                            choices[answer.id] = nil
                                            rejected.remove(answer.id)
                                            advice.cache.decline(group, false)
                                            payments[item.id] = label
                                        }
                                    }
                                }
                            }
                        }
                        if !answer.bulkEligible {
                            Text("Check each payment before choosing a category.").font(.footnote)
                        }
                        if group.items.contains(where: { payments[$0.id] != nil }) {
                            Text("Individual choices staged. Clear these to select the entire group.").font(.caption)
                        } else if group.items.count == 1 || answer.bulkEligible {
                            Button(group.items.count == 1 ? "Select \(answer.category) for this payment" : "Accept \(answer.category) for all \(group.items.count)") {
                                choose(answer.id, answer.category)
                            }.buttonStyle(.borderless)
                            Menu(choices[answer.id].map { "Selected · " + $0 } ?? "Edit category") {
                                ForEach(batch.categories, id: \.self) { name in
                                    Button(name) { choose(answer.id, name) }
                                }
                            }
                        }
                        Button(rejected.contains(answer.id) ? "Undo rejection" : "Reject") {
                            choices[answer.id] = nil
                            for item in group.items { payments[item.id] = nil }
                            if rejected.insert(answer.id).inserted { advice.cache.decline(group, true) }
                            else { rejected.remove(answer.id); advice.cache.decline(group, false) }
                        }.buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    private func group(_ id: UUID) -> CategoryReview.Group? {
        byID[id]
    }

    private func choose(_ id: UUID, _ category: String) {
        rejected.remove(id)
        if let group = byID[id] {
            advice.cache.decline(group, false)
            for item in group.items { payments[item.id] = nil }
        }
        choices[id] = category
    }

    private func commit() {
        busy = true
        let snapshot = session, selected = choices, singles = payments, source = payload, previous = initial
        Task {
            defer { busy = false }
            do {
                let (updated, refreshed) = try await Task.detached(priority: .userInitiated) {
                    let edits = try snapshot.applying(selected, payments: singles, to: previous, in: source)
                    return (edits, try CategoryReview(source, edits: edits))
                }.value
                try save(previous, updated, refreshed)
                afterSave = refreshed
                saved = updated
            } catch { message = error.localizedDescription }
        }
    }
}

extension BatchReviewScreen {
    @ViewBuilder private func automatic(_ run: AutomaticReview) -> some View {
        Section("All pending groups") {
            Text("\(run.session.pendingCount) groups · \(run.pendingPayments) payments").font(.headline)
            Text("\(run.choices.count) \(activated ? "applied" : "clear matches") · \(run.payments) payments")
                .foregroundStyle(.tint).font(.headline).accessibilityIdentifier("all.count")
            Text("\(run.held.count) need review · \(run.paymentCount(Set(run.held.keys))) payments\n\(run.unanswered) unanswered · \(run.unansweredPayments) payments\n\(run.session.excluded.count + run.withheld.count) kept local · \(run.localPayments) payments")
                .font(.subheadline.monospacedDigit()).accessibilityIdentifier("all.coverage")
            if !activated {
                let unfamiliar = run.labels.count
                if unfamiliar > 0 {
                    Button("Check unfamiliar names (\(unfamiliar - deselected.count) selected)") { showingLabels = true }
                        .accessibilityIdentifier("all.labels")
                }
                if run.request.businesses.isEmpty && run.choices.isEmpty {
                    Text("No new public names to research. Review pending expenses manually or check protected payments in the list.")
                } else {
                    Text("Confirm selected names are public. Apply clear matches now. After paste, apply only supported, unmixed estimates of at least 90%. No future rules.")
                    Button("Confirm names and prepare all") {
                        var next = run
                        next.exclude(deselected)
                        advance(next, results: [])
                    }.buttonStyle(.borderedProminent).accessibilityIdentifier("all.start")
                        .disabled(unfamiliar > 0 && !checkedLabels)
                }
                Button("Preview only") {
                    plan = nil
                    prepare(MerchantSession(review))
                }
            } else {
                Button("Undo entire review", role: .destructive) {
                    do {
                        if let saved { try save(saved, initial, review) }
                        if let originalAdvice { advice.cache = originalAdvice }
                        self.saved = nil
                        activated = false
                        deselected = []
                        checkedLabels = false
                        plan = AutomaticReview(session, cache: advice.cache)
                        prompt = ""
                        reply = ""
                    } catch { message = error.localizedDescription }
                }
            }
        }
        if activated && !run.request.businesses.isEmpty {
            Section("Research worldwide") {
                Text("\(run.request.businesses.count) public businesses · \(prompt.utf8.count) bytes. Copy into a separate Codex task. If its output limit is reached, paste a complete subset and copy only what remains.")

                Button("Inspect request") { inspecting.toggle() }
                if inspecting {
                    Text(verbatim: prompt).font(.caption).accessibilityIdentifier("all.prompt")
                }
                Button(copied ? "Copied · Copy again" : "Copy all unanswered businesses") {
                    UIPasteboard.general.setItems([["public.utf8-plain-text":prompt]], options:[.localOnly:true])
                    copied = true
                }.accessibilityIdentifier("all.copy")
                PasteButton(payloadType: String.self) { if let value = $0.first { reply = value } }
                TextEditor(text: $reply).frame(height: 90).autocorrectionDisabled().accessibilityLabel("Full AI reply")
                Button("Validate and apply clear 90%+ results") {
                    do {
                        var next = run
                        let results = try next.receive(reply)
                        advance(next, results: results)
                    } catch { message = error.localizedDescription }
                }.disabled(reply.isEmpty).accessibilityIdentifier("all.apply")
            }
        }
        if !run.choices.isEmpty {
            DisclosureGroup(activated ? "Applied categories" : "Inspect clear matches") {
                ForEach(run.session.groups) { group in
                    if let id = run.session.ids[group.id], let label = run.choices[id] {
                        Text(verbatim: group.first.merchant + " · " + label + " · " + String(group.items.count) + " payments")
                    }
                }
            }
        }
        if !run.exceptionGroups.isEmpty && (activated || run.request.businesses.isEmpty) {
            if !run.held.isEmpty {
                Text("Mixed, low confidence or insufficient evidence. No categories applied to these groups.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button("Review exceptions in Manual Review") {
                manual(run.exceptionGroups)
                dismiss()
            }.accessibilityIdentifier("all.exceptions")
        }
        localGroups
        if activated && run.request.businesses.isEmpty {
            Button("Finish and keep labels") { closeOperation(undo: false) }
        }
    }

    private func closeOperation(undo: Bool) {
        do {
            let expected = saved ?? initial
            var updated = undo ? try expected.undoReview(in: payload) : expected
            updated.reviewTicket = nil
            try save(expected, updated, CategoryReview(payload, edits: updated))
            dismiss()
        } catch { message = error.localizedDescription }
    }

    private func advance(_ next: AutomaticReview, results: [MerchantAnswer]) {
        let expected = saved ?? initial
        let baseline = initial, source = payload
        busy = true
        Task {
            defer { busy = false }
            do {
                let request = try next.request.compactPrompt()
                let (updated, fresh) = try await Task.detached(priority: .userInitiated) {
                    var edits = next.choices.isEmpty ? baseline :
                        try next.session.applying(next.choices, assisted: true, to: baseline, in: source)
                    edits.reviewTicket = try ReviewTicket(next)
                    return (edits, try CategoryReview(source, edits: edits))
                }.value
                try save(expected, updated, fresh)
                saved = updated
                if !activated { originalAdvice = advice.cache }
                if !results.isEmpty { advice.cache.record(results, session: next.session) }
                prompt = request
                inspecting = false
                plan = next
                activated = true
                reply = ""
                copied = false
            } catch { message = error.localizedDescription }
        }
    }
}
