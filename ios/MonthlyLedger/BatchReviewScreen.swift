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
    let manual: () -> Void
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

    init(payload: DashboardPayload, initial: DashboardEdits, review: CategoryReview, manual: @escaping () -> Void,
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
                if let saved {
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
            .id(saved != nil ? "receipt" : answers.isEmpty ? "exchange" : "preview")
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                guard batch == nil else { return }
                prepare(session)
            }
            .navigationTitle("AI-assisted Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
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
            Button("Open list review") { manual(); dismiss() }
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
