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
                    Text("Paste an image or text. For tables, separate columns with tabs or | and use headers such as Ticker, Value, Qty or Weight.").font(.caption)
                    if reading { ProgressView("Reading on this device…") }
                    Text("Use one complete total per broker for the same day. Compare each image with the draft. Add missed positions by hand. Only reviewed values are saved.")
                        .font(.footnote)
                    TextField("Snapshot date YYYY-MM-DD", text: $date)
                }
                ForEach($scans) { $scan in
                    Section {
                        if let image = images[scan.id] {
                            DisclosureGroup("Compare screenshot") {
                                Image(uiImage: image).resizable().scaledToFit()
                            }
                        }
                        if !scan.observed.isEmpty {
                            DisclosureGroup("Observed text · check unresolved rows") {
                                Text(scan.observed).font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                        if !scan.warning.isEmpty { Text(scan.warning).foregroundStyle(.orange) }
                        if !scan.suggestion.isEmpty { Text("Detected \(scan.suggestion)").font(.caption) }
                        Picker("Broker", selection: $scan.broker) {
                            Text("Choose").tag("")
                            ForEach(BrokerageScan.brokers + ["Other"], id: \.self) { Text($0).tag($0) }
                        }
                        if scan.broker == "Other" { TextField("Broker name", text: $scan.other) }
                        TextField("Account label or group", text: $scan.account)
                        if scan.broker == "IBKR" {
                            Toggle("This total covers all my IBKR accounts once", isOn: $scan.combined)
                        }
                        Picker("Currency", selection: $scan.currency) {
                            Text("Choose").tag("")
                            ForEach(["AUD","USD","CNY"], id: \.self) { Text($0).tag($0) }
                        }
                        amount("Account total", $scan.total)
                        if !scan.available.isEmpty { Text("可用 · \(scan.available) available. Enter only verified cash below.") }
                        amount("Cash", $scan.cash)
                        amount("Reported market value", $scan.market)
                        Text("Use only values in the account currency. Percentage values are derived from total and rounded to cents. Leave unknown fields blank. Exclude buying power and P&L.")
                            .font(.footnote)
                        ForEach($scan.positions) { $position in
                            VStack(alignment: .leading) {
                                TextField("Symbol or code", text: $position.symbol)
                                amount("Market value", $position.value)
                                amount("Or % of account total", $position.weight)
                                TextField("Exchange or MIC if known", text: $position.exchange)
                                TextField("Quote currency if known", text: $position.quote)
                                amount("Quantity", $position.quantity)
                                Button("Remove position", role: .destructive) {
                                    scan.positions.removeAll { $0.id == position.id }
                                }.buttonStyle(.borderless)
                            }
                        }
                        Button("Add position") { scan.positions.append(.init()) }
                        Toggle("I checked this account, currency and date", isOn: $scan.checked)
                        Button("Remove screenshot", role: .destructive) {
                            let id = scan.id
                            images[id] = nil
                            scans.removeAll { $0.id == id }
                        }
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
