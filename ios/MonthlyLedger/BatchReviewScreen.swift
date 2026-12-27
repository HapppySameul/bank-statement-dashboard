import SwiftUI

struct BatchReviewScreen: View {
    let payload: DashboardPayload
    @State private var initial: DashboardEdits
    @State private var review: CategoryReview
    let save: (DashboardEdits, DashboardEdits, CategoryReview) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var session: MerchantSession
    @State private var names = [String: String]()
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
    @State private var verified = false
    @State private var search = ""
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
                } else { selection }
            }
            .scrollDismissesKeyboard(.interactively)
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

    private var selection: some View {
        Group {
            Section("Developer mode · Codex") {
                Text("Select public businesses only. Never enter a person, reference or private payee. Check the name and any ABN before sharing.")
                Text("\(session.groups.count) eligible groups · \(names.count) selected")
                Button("Prepare batch") {
                    do {
                        let next = try session.makeBatch(names)
                        prompt = try provider.request(next)
                        verified = false
                        batch = next
                    } catch { message = error.localizedDescription }
                }.disabled(!(1...30).contains(names.count) || names.values.contains(where: { $0.isEmpty }))
            }
            Section {
                TextField("Find a merchant locally", text: $search)
                ForEach(session.groups.filter { search.isEmpty || $0.first.merchant.localizedCaseInsensitiveContains(search) }) { group in
                    VStack(alignment: .leading) {
                        Toggle(isOn: Binding(get: { names[group.id] != nil }, set: {
                            names[group.id] = $0 ? MerchantSession.publicBrand(group) ?? "" : nil
                        })) {
                            Text(verbatim: group.first.merchant)
                            Text("\(group.items.count) expenses · \(group.suggestion ?? "No local suggestion")").font(.caption)
                        }.accessibilityIdentifier("batch.select." + group.first.merchant)
                        if let abn = group.first.abn { Text("ABN \(abn)").font(.caption) }
                        if names[group.id] != nil {
                            TextField("Public trading name", text: Binding(get: { names[group.id] ?? "" }, set: { names[group.id] = $0 }))
                                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                        }
                    }
                }
            } header: { Text("Choose up to 30") }
              footer: { Text("Previous choices stay in Manual Review. Only selected public names, validated ABNs, random IDs and standard categories enter the prompt.") }
        }
    }

    private func exchange(_ batch: MerchantBatch) -> some View {
        Section("Step 2 · \(batch.businesses.count) businesses") {
            Text("Share the prompt with a separate Codex task using your own quota. Keep this screen open. There is no API connection or billing here.")
            Button("Inspect exact prompt") { inspecting.toggle() }
            if inspecting {
                Text(verbatim: prompt).font(.caption).accessibilityIdentifier("batch.prompt")
            }
            ForEach(batch.businesses, id: \.id) { business in
                Text(verbatim: business.name + (business.abn.map { " · ABN " + $0 } ?? ""))
            }
            Toggle("Only public business details", isOn: $verified)
            ShareLink(item: prompt) { Label("Share Codex prompt", systemImage: "square.and.arrow.up") }.disabled(!verified)
            Button("Change selection") { self.batch = nil; prompt = ""; reply = "" }
            Text("Paste JSON reply").font(.headline)
            TextEditor(text: $reply).frame(minHeight: 105).font(.caption.monospaced())
                .keyboardType(.asciiCapable).autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityLabel("Paste JSON reply")
            Button("Validate and preview") {
                do { answers = try provider.validate(reply, for: batch) }
                catch { message = error.localizedDescription }
            }
        }
    }

    private func preview(_ batch: MerchantBatch) -> some View {
        Group {
            Section("Step 3 · Check suggestions") {
                ProgressView(value: Double(choices.count + rejected.count), total: Double(answers.count))
                Text("\(choices.count) accepted · \(rejected.count) rejected · \(answers.count) total")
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
                        ForEach(answer.sources, id: \.self) { link in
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
