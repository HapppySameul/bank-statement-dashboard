import SwiftUI
import PhotosUI

struct BrokeragePhotos: View {
    let finish: (String?) -> Void
    @State private var selection: [PhotosPickerItem] = []
    @State private var scans: [BrokerageScan] = []
    @State private var images: [UUID:UIImage] = [:]
    @State private var reading = false
    @State private var date = ""
    @State private var fxDate = ""
    @State private var source = ""
    @State private var rates: [String:String] = [:]
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PhotosPicker(selection: $selection, maxSelectionCount: 6, matching: .images) {
                        Label("Choose screenshots", systemImage: "photo.on.rectangle")
                    }
                    PasteButton(supportedContentTypes: [.image, .plainText]) { providers in
                        guard let provider = providers.first else { return }
                        reading = true
                        let photo = provider.hasItemConformingToTypeIdentifier("public.image")
                        provider.loadDataRepresentation(forTypeIdentifier: photo ? "public.image" : "public.plain-text") { data, _ in
                            Task { @MainActor in
                                defer { reading = false }
                                guard let data, data.count <= 25_000_000 else { error = "Unable to read pasted content."; return }
                                if photo { await addPhoto(data) }
                                else if let text = String(data: data, encoding: .utf8) { scans.append(.pasted(text)) }
                                else { error = "Paste UTF-8 text or an image." }
                            }
                        }
                    }
                    if reading { ProgressView("Reading on this device…") }
                    if scans.isEmpty {
                        Text("Read locally. Compare the draft before saving. Paste an image or a table with Ticker and Value or Weight columns.")
                            .font(.footnote)
                        Button("Enter manually") { scans.append(.init()) }
                    } else {
                        Text("Accounts \(scans.count) · Holdings \(scans.reduce(0) { $0 + $1.positions.count }) · Replaces brokerage snapshot")
                            .font(.subheadline)
                        TextField("Snapshot date YYYY-MM-DD", text: $date)
                    }
                }
                ForEach($scans) { $scan in
                    ScanCard(scan: $scan, image: images[scan.id]) {
                        let id = scan.id
                        images[id] = nil
                        scans.removeAll { $0.id == id }
                    }
                }
                let foreign = Set(scans.map(\.currency)).subtracting(["","AUD"]).sorted()
                if !foreign.isEmpty {
                    Section("Exchange rates") {
                        ForEach(foreign, id: \.self) { code in
                            amount("AUD per \(code)", Binding(get: { rates[code] ?? "" }, set: { rates[code] = $0 }))
                        }
                        TextField("Rate date YYYY-MM-DD", text: $fxDate)
                        TextField("Rate source", text: $source)
                    }
                }
            }
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .disabled(reading)
            .navigationTitle("Review screenshots")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { finish(nil) } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Preview") {
                        do {
                            finish(try BrokerageScan.snapshot(scans, date: date, rates: rates, fxDate: fxDate, source: source))
                        } catch { self.error = error.localizedDescription }
                    }.disabled(scans.isEmpty || reading)
                }
            }
            .alert("Check the draft", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
            .task(id: selection) {
                guard !selection.isEmpty else { return }
                reading = true
                for item in selection {
                    guard !Task.isCancelled else { return }
                    if let data = try? await item.loadTransferable(type: Data.self) { await addPhoto(data) }
                    else { error = "Could not open a photo. Check the selection and retry." }
                }
                reading = false
                selection = []
            }
            #if targetEnvironment(simulator)
            .onAppear {
                if let fixture = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("-ScanDraft") }), scans.isEmpty {
                    date = "2025-01-01"
                    var scan = BrokerageScan()
                    if fixture != "-ScanDraftEmpty" {
                        scan = .pasted("Betashares Direct\nHOLDINGS\nTEST|A$60.00\nDEMO|A$40.00")
                        if fixture == "-ScanDraftFull" {
                            scan.total = "100.00"
                            scan.account = "Sample"
                            scan.warning = ""
                        }
                    }
                    scans = [scan]
                }
            }
            #endif
            .privacySensitive()
        }
    }

    @MainActor private func addPhoto(_ data: Data) async {
        guard data.count <= 25_000_000, let image = UIImage(data: data) else {
            error = "Could not open image. Select a screenshot under 25 MB."
            return
        }
        let scan = await Task.detached(priority: .userInitiated) {
            (try? BrokerageScan.recognize(data)) ?? BrokerageScan(warning: "Vision unavailable. Enter values manually.")
        }.value
        guard !Task.isCancelled else { return }
        images[scan.id] = image
        scans.append(scan)
    }

    private func amount(_ label: String, _ value: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField(label, text: value).multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
        }
    }
}

private struct ScanCard: View {
    @Binding var scan: BrokerageScan
    let image: UIImage?
    let remove: () -> Void
    private var unresolved: Int {
        [scan.broker, scan.currency, scan.account, scan.total].filter(\.isEmpty).count +
        scan.positions.filter { $0.symbol.isEmpty || ($0.value.isEmpty && $0.weight.isEmpty) }.count +
        (scan.positions.isEmpty ? 1 : 0) + (scan.hasWeights && scan.weightBase.isEmpty ? 1 : 0)
    }

    var body: some View {
        Section {
            HStack {
                Picker("Broker", selection: $scan.broker) {
                    Text("Broker").tag("")
                    ForEach(BrokerageScan.brokers + ["Other"], id: \.self) { Text($0).tag($0) }
                }
                Picker("Currency", selection: $scan.currency) {
                    Text("Currency").tag("")
                    ForEach(["AUD","USD","CNY"], id: \.self) { Text($0).tag($0) }
                }
            }.labelsHidden().pickerStyle(.menu)
            if scan.broker == "Other" { TextField("Broker name", text: $scan.other) }
            LabeledContent("Account total") {
                TextField("Account total", text: $scan.total).multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
            }
            TextField(scan.individual ? "Distinct account ID" : "Account label or group", text: $scan.account)
            if unresolved > 0 || !scan.warning.isEmpty {
                Text("\(unresolved) unresolved · \(scan.positions.count) holdings").font(.headline).foregroundStyle(.orange)
                if !scan.warning.isEmpty { Text(scan.warning).font(.footnote) }
            }
            NavigationLink {
                ScanAssistance(scan: $scan)
            } label: {
                Label("AI help with this scan", systemImage: "sparkles").foregroundStyle(.tint)
            }
            if image != nil || !scan.observed.isEmpty {
                DisclosureGroup("Compare screenshot and text") {
                    if let image { Image(uiImage: image).resizable().scaledToFit() }
                    Text(scan.observed).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            if scan.hasWeights {
                Picker("Current weights", selection: $scan.weightBasis) {
                    Text("Choose basis").tag("")
                    Text("Account total").tag("account")
                    Text("Holdings only").tag("holdings")
                }.onChange(of: scan.weightBasis) { _, _ in scan.checked = false }
                if scan.weightBasis == "holdings" {
                    TextField("Reported holdings value", text: $scan.market)
                }
                Text("Use only the basis printed for current allocations. Exclude targets and verify the denominator.").font(.footnote)
            }
            if !scan.positions.isEmpty {
                ForEach($scan.positions) { $position in
                    PositionRow(position: $position, total: scan.total) {
                        scan.positions.removeAll { $0.id == position.id }
                    }
                }
            }
            Button("Add position") { scan.positions.append(.init()) }
            if scan.broker == "IBKR" && !scan.individual {
                Toggle("This total covers all my IBKR accounts once", isOn: $scan.combined)
            }
            DisclosureGroup("Cash, market value and account coverage") {
                Toggle("Individual account with a distinct ID", isOn: $scan.individual)
                    .onChange(of: scan.individual) { _, _ in scan.combined = false; scan.checked = false }
                if !scan.available.isEmpty { Text("Available funds are not verified cash.") }
                TextField("Cash", text: $scan.cash)
                if !scan.hasWeights || scan.weightBasis != "holdings" {
                    TextField("Reported market value", text: $scan.market)
                }
                Text("Use one combined total or separate IDs. Never mix the two. Only enter amounts in account currency.").font(.footnote)
            }
            if let warning = scan.reconciliationWarning {
                Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if scan.hasWeights && (scan.total.isEmpty || scan.weightBase.isEmpty) {
                Text("Allocation preview only. Enter the verified total and confirm the percentage basis.").font(.footnote)
            }
            Toggle("I checked this account, currency and date", isOn: $scan.checked)
            Button("Remove screenshot", role: .destructive, action: remove)
        }
        .onChange(of: scan.reconciliationWarning) { _, _ in scan.checked = false }
    }
}

private struct ScanAssistance: View {
    @Binding var scan: BrokerageScan
    @Environment(\.dismiss) private var dismiss
    @State private var reply = ""
    @State private var problem = ""

    var body: some View {
        Form {
            Text("Nothing is sent automatically. If you choose to share a screenshot with an AI service, hide identifiers first. The service can see your financial data.")
            Button("Copy extraction prompt") { UIPasteboard.general.string = BrokerageScan.aiPrompt }
            DisclosureGroup("Read prompt") { Text(BrokerageScan.aiPrompt).textSelection(.enabled) }
            Section("Paste the whole reply") {
                TextEditor(text: $reply).frame(minHeight: 130).accessibilityLabel("AI reply")
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                if !problem.isEmpty { Text(problem).foregroundStyle(.orange) }
                Button("Fill missing fields") {
                    do {
                        scan = try scan.fillingMissing(from: reply)
                        problem = ""
                        reply = ""
                        dismiss()
                    } catch { problem = error.localizedDescription }
                }.disabled(reply.isEmpty)
            }
        }
        .navigationTitle("AI help")
    }
}

private struct PositionRow: View {
    @Binding var position: BrokerageScan.Position
    let total: String
    let remove: () -> Void

    private var allocation: String {
        if !position.weight.isEmpty { return position.weight + "%" }
        guard let raw = BrokerageScan.amount(total), let base = Double(raw), base > 0,
              let part = BrokerageScan.amount(position.value), let value = Double(part) else { return "—" }
        return (value / base).formatted(.percent.precision(.fractionLength(1)))
    }

    var body: some View {
        DisclosureGroup {
            TextField("Symbol or code", text: $position.symbol)
            TextField("Market value", text: $position.value)
            TextField("Or current weight (%)", text: $position.weight)
            TextField("Quantity", text: $position.quantity)
            TextField("Exchange or MIC if known", text: $position.exchange)
            TextField("Quote currency if known", text: $position.quote)
            Button("Remove position", role: .destructive, action: remove)
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(position.symbol.isEmpty ? "Edit holding" : position.symbol).bold()
                    if !position.quantity.isEmpty { Text(position.quantity + " units").font(.caption) }
                }
                Spacer()
                Text(position.value.isEmpty ? "—" : position.value)
                Text(allocation).foregroundStyle(.secondary)
            }.monospacedDigit()
        }
    }
}
