import SwiftUI

struct BatchReviewScreen: View {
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

    init(payload: DashboardPayload, initial: DashboardEdits, review: CategoryReview,
         save: @escaping (DashboardEdits, DashboardEdits, CategoryReview) throws -> Void) {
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
                        Label("Saved \(choices.count) groups", systemImage: "checkmark.circle.fill")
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
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                guard batch == nil else { return }
                let all = session.makeBatch()
                batch = all
                do { prompt = try provider.request(all) }
                catch { message = error.localizedDescription }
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

    @ViewBuilder private func exchange(_ batch: MerchantBatch) -> some View {
        let total = batch.businesses.count
        Section("All pending groups") {
            Text("\(total) ready · \(session.pendingCount - total) kept local")
                .font(.headline).accessibilityIdentifier("batch.count")
            Text("Unknown, private, conflicting or previously reviewed merchants and non-expenses stay in manual or list review.").font(.footnote)
        }
        if total > 0 {
            Section("1 · Check and copy") {
                Text("Only recognized public names, validated ABNs, random IDs and standard categories are included. Paste into a separate Codex task using your quota. Keep this screen open.")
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
                        received += next
                        copied = false
                        reply = ""
                        inspecting = false
                        if remaining.businesses.isEmpty { answers = received }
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
                    Button("Continue importing remaining results") { answers = [] }
                }
                ProgressView(value: Double(choices.count + rejected.count), total: Double(answers.count))
                Text("\(choices.count) accepted · \(rejected.count) rejected · \(answers.count) total")
                if answers.contains(where: { $0.omitted > 0 }) {
                    Text("Some sources were unusable. Affected suggestions need individual review.").font(.callout.bold())
                }
                Text("Check sources independently. Only high-confidence, sourced single payments qualify for bulk selection. Use Manual Review to split groups. No future rules will be saved.").font(.footnote)
                Button("Select eligible singles") {
                    for answer in answers where answer.bulkEligible && !rejected.contains(answer.id) &&
                        choices[answer.id] == nil && group(answer.id)?.items.count == 1 {
                        choices[answer.id] = answer.category
                    }
                }
                Button("Confirm \(choices.count) groups") { commit() }.disabled(choices.isEmpty)
            }
            ForEach(answers) { answer in
                if let group = group(answer.id) {
                    Section {
                        Text(verbatim: group.first.merchant).font(.headline)
                        if let business = batch.businesses.first(where: { $0.id == answer.id }) {
                            Text(verbatim: business.name + (business.abn.map { " · ABN " + $0 } ?? ""))
                        }
                        Text("\(answer.category) · \(answer.confidence.rawValue) confidence")
                        Text(verbatim: answer.explanation).font(.callout)
                        if answer.omitted > 0 {
                            Label("Removed \(answer.omitted) unusable source(s). Confidence set to low. Check manually.", systemImage: "exclamationmark.triangle")
                                .font(.callout)
                        }
                        ForEach(Array(answer.sources.enumerated()), id: \.offset) { _, link in
                            Text(verbatim: link).font(.caption).textSelection(.enabled)
                        }
                        DisclosureGroup("Check \(group.items.count) expenses") {
                            ForEach(group.items) { item in
                                Text(verbatim: item.date + " · " + item.description).font(.caption)
                            }
                        }
                        if !answer.bulkEligible {
                            Text("Uncertain or mixed · check each payment in Manual Review.")
                        }
                        if group.items.count == 1 || answer.bulkEligible {
                            Button("Accept \(answer.category) for all \(group.items.count)") {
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
                            if !rejected.insert(answer.id).inserted { rejected.remove(answer.id) }
                        }.buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    private func group(_ id: UUID) -> CategoryReview.Group? {
        session.groups.first { session.ids[$0.id] == id }
    }

    private func choose(_ id: UUID, _ category: String) {
        rejected.remove(id)
        choices[id] = category
    }

    private func commit() {
        busy = true
        let snapshot = session, selected = choices, source = payload, previous = initial
        Task {
            defer { busy = false }
            do {
                let (updated, refreshed) = try await Task.detached(priority: .userInitiated) {
                    let edits = try snapshot.applying(selected, to: previous, in: source)
                    return (edits, try CategoryReview(source, edits: edits))
                }.value
                try save(previous, updated, refreshed)
                saved = updated
            } catch { message = error.localizedDescription }
        }
    }
}
