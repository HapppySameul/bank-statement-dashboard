import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct DashboardScreen: View {
    private enum Source: String, CaseIterable, Identifiable {
        case device = "On-device ledger"
        case desktop = "Desktop snapshot"

        var id: Self { self }
    }

    private struct Report {
        let html: String
        let payload: DashboardPayload
        let key: ReportKey
        var isDesktop: Bool { key == .desktop }
    }

    @ObservedObject var store: LedgerStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var isPickingFiles = false
    @State private var isPickingFolder = false
    @State private var managingPasswords = false
    @State private var showingReview = false
    @State private var categorising = false
    @State private var changedCategories = false
    @State private var source: Source
    @State private var report: Report?
    @State private var isChoosingFile = false
    @State private var isPickingRules = false
    @State private var proposedRules: MerchantLibrary?
    @State private var confirmingRemoval = false
    @State private var categoryCopy: [String: String]?
    @State private var isEditingRates = false
    @State private var isImporting = false
    @State private var problem: String?
    @AppStorage("ledger.displayCurrency") private var displayCode = "AUD"
    @State private var rates = CurrencyBar.cached()

    private var currencyScript: String {
        guard displayCode != "AUD", let (quote, aud) = rates?.ratio(displayCode) else {
            return "setLedgerCurrency('AUD', 1n, 1n)"
        }
        return "setLedgerCurrency('\(displayCode)', \(quote)n, \(aud)n)"
    }

    @State private var sampleEdits = DashboardEdits()

    private var usdDates: [String] {
        guard source == .device, store.sample == nil else { return [] }
        return Set(store.ledger.brokerageStatements.filter { $0.currency == "USD" }.map(\.end)).sorted(by: >)
    }

    init(store: LedgerStore) {
        self.store = store
        _source = State(initialValue: store.dashboard.desktop != nil && !store.hasStatements ? .desktop : .device)
    }

    private enum ReportKey: Equatable {
        case device(Int), sample, desktop, empty, importing
    }

    private var reportKey: ReportKey {
        if source == .desktop { return .desktop }
        if store.sample != nil { return .sample }
        if store.isImporting { return .importing }
        return store.hasStatements ? .device(store.ledgerRevision) : .empty
    }

    @ViewBuilder
    private var importActions: some View {
        Group {
            Button { isPickingFiles = true } label: {
                Label("Import PDFs", systemImage: "doc.badge.plus")
            }
            Button { isPickingFolder = true } label: {
                Label("Import folder", systemImage: "folder.badge.plus")
            }
        }
        .disabled(store.isImporting || store.storageError != nil)
        Button { isChoosingFile = true } label: {
            Label("Import Desktop Dashboard", systemImage: "square.and.arrow.down")
        }
        if source == .device && store.sample == nil {
            if store.dashboard.desktop != nil, let report, report.key == reportKey, !report.isDesktop {
                Button { previewChoices(in: report) } label: {
                    Label("Copy reviewed categories", systemImage: "checklist.checked")
                }
            }
            Button { isPickingRules = true } label: {
                Label("Import merchant rules", systemImage: "list.bullet.rectangle")
            }
            if store.dashboard.merchantLibrary != nil {
                Button("Remove imported rules", role: .destructive) { confirmingRemoval = true }
            }
        }
        Button { store.presentingResults = true } label: {
            Label("Import results", systemImage: "checklist")
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if store.dashboard.desktop != nil {
                    Picker("Report source", selection: $source) {
                        ForEach(Source.allCases) { source in Text(source.rawValue).tag(source) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                if let error = store.storageError ?? store.dashboardStorageError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .padding()
                }
                if reportKey == .empty {
                    ContentUnavailableView {
                        Label("Monthly Ledger", systemImage: "chart.bar.xaxis")
                    } description: {
                        Text("Import bank or brokerage statements to see your spending, balances and investments.")
                    } actions: {
                        Button("Import PDFs") { isPickingFiles = true }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.isImporting || store.storageError != nil)
                        Button("Explore sample") { store.showSample() }
                    }
                } else if let report, report.key == reportKey {
                    Button { categorising = true } label: {
                        Label("Review categories", systemImage: "checklist")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .background(.thinMaterial)
                    .sheet(isPresented: $categorising, onDismiss: {
                        if changedCategories {
                            changedCategories = false
                            Task { await load(source) }
                        }
                    }) {
                        let isSample = report.key == .sample
                        let edits = report.isDesktop ? store.dashboard.desktopEdits :
                            isSample ? sampleEdits : store.dashboard.deviceEdits
                        CategoryReviewScreen(payload: report.payload, initial: edits) { expected, updated in
                            let current = report.isDesktop ? store.dashboard.desktopEdits :
                                isSample ? sampleEdits : store.dashboard.deviceEdits
                            guard expected == current, !report.isDesktop || report.payload.generatedAt == store.dashboard.desktop?.generatedAt else { throw DashboardError.missingTransaction }
                            guard report.key == reportKey else { throw DashboardError.missingTransaction }
                            if isSample { sampleEdits = updated }
                            else { try store.saveCategoryReview(updated, desktop: report.isDesktop) }
                            changedCategories = true
                        }
                        .environment(\.displayMoney, DisplayMoney(code: displayCode, table: rates))
                    }
                    CurrencyBar(code: $displayCode, table: $rates)
                    DashboardWebView(html: report.html, currencyScript: currencyScript,
                                     pickStatements: report.isDesktop || store.sample != nil ? nil : { isPickingFiles = true }) { ids, category, merchant, future in
                        if store.sample != nil && !report.isDesktop {
                            if ids.count > 1 {
                                return try sampleEdits.reviewExpenses(category, ids: ids, in: report.payload)
                            }
                            return try sampleEdits.save(category, for: ids[0], in: report.payload,
                                                        allFromMerchant: merchant, forFuture: future)
                        }
                        return try store.saveDashboardCategory(category, for: ids, in: report.payload,
                                                               desktop: report.isDesktop, merchant: merchant, future: future)
                    }
                    .id(source)
                } else if problem != nil {
                    ContentUnavailableView("Dashboard unavailable", systemImage: "chart.bar.xaxis",
                                           description: Text("Try opening the dashboard again."))
                } else {
                    ProgressView("Preparing dashboard…").frame(maxHeight: .infinity)
                }
            }
            .navigationTitle(store.sample != nil && source == .device ? "Sample dashboard" : "Dashboard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        if source == .device && !(store.sample ?? store.ledger).statements.isEmpty {
                            Button { showingReview = true } label: {
                                Label("Monthly review", systemImage: "calendar")
                            }
                        }
                        if !usdDates.isEmpty {
                            Button { isEditingRates = true } label: {
                                Label("USD Exchange Rates", systemImage: "arrow.left.arrow.right")
                            }
                        }
                        Button { managingPasswords = true } label: {
                            Label("Saved PDF passwords", systemImage: "key")
                        }
                        if store.sample != nil {
                            Button("Exit sample") { store.hideSample() }
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu { importActions } label: {
                        Text("Import")
                    }
                    .disabled(isImporting)
                }
            }
            .overlay {
                if isImporting {
                    ProgressView("Reading dashboard…")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .task(id: reportKey) {
                // Avoid rebuilding the web report for each PDF in a batch.
                if reportKey == .importing { return }
                report = nil
                if reportKey != .empty { await load(source) }
            }
            .onChange(of: store.ledgerRevision) { _, _ in source = .device }
            .onChange(of: store.sample != nil) { _, _ in sampleEdits = DashboardEdits() }
            .sheet(isPresented: $showingReview) {
                NavigationStack { ReviewScreen(store: store) }
                    .environment(\.displayMoney, DisplayMoney(code: displayCode, table: rates))
            }
            .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: [.pdf], allowsMultipleSelection: true) {
                switch $0 {
                case .success(let urls):
                    Task { await store.importFiles(urls) }
                case .failure(let error): store.reportPickerFailure(error)
                }
            }
            .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder], allowsMultipleSelection: false) {
                switch $0 {
                case .success(let urls):
                    Task { await store.importFiles(urls, folders: true) }
                case .failure(let error): store.reportPickerFailure(error)
                }
            }
            .sheet(isPresented: $store.presentingResults) { ImportReportScreen(store: store) }
            .sheet(isPresented: $managingPasswords) { SavedPasswordsScreen() }
            .task { await store.drainInbox() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await store.drainInbox() } }
            }
            .onOpenURL { url in
                guard url.isFileURL, url.pathExtension.lowercased() == "pdf" else { return }
                Task { await store.importFiles([url]) }
            }
            .sheet(isPresented: $isEditingRates) {
                StatementRatesScreen(dates: usdDates, rates: store.ledger.usdToAUDByDate ?? [:],
                                     onSave: store.saveUSDRates)
            }
            .fileImporter(isPresented: $isPickingRules, allowedContentTypes: [.json]) { result in
                Task {
                    do { proposedRules = try await store.readMerchantLibrary(result.get()) }
                    catch { problem = error.localizedDescription }
                }
            }
            .confirmationDialog("Apply desktop rules to expenses on all device accounts?",
                                isPresented: Binding(get: { proposedRules != nil }, set: { if !$0 { proposedRules = nil } }),
                                titleVisibility: .visible, presenting: proposedRules) { rules in
                if rules.overrideCount > 0 {
                    Button("Suggest \(rules.overrideCount) saved choices") {
                        replaceRules(rules.overridesOnly)
                    }
                }
                if rules.aliasCount > 0 {
                    Button("Also apply \(rules.aliasCount) aliases automatically") {
                        replaceRules(rules)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Saved choices appear as suggestions for review. Aliases can categorise matching expenses automatically. This replaces the previous import and keeps your corrections and account rules.")
            }
            .confirmationDialog("Copy confirmed categories from the desktop snapshot?",
                                isPresented: Binding(get: { categoryCopy != nil }, set: { if !$0 { categoryCopy = nil } }),
                                titleVisibility: .visible, presenting: categoryCopy) { matches in
                Button("Copy \(matches.count) reviewed categories") {
                    do { try store.copyConfirmedCategories(matches) }
                    catch { problem = error.localizedDescription }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Each match has the same bank and last four digits, date, debit or credit and original description. This keeps existing reviews and creates no future rules.")
            }
            .confirmationDialog("Remove imported rules from all device accounts?",
                                isPresented: $confirmingRemoval, titleVisibility: .visible) {
                Button("Remove imported rules", role: .destructive) { replaceRules(nil) }
            }
            .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.html]) { result in
                Task {
                    isImporting = true
                    defer { isImporting = false }
                    do {
                        try await store.importDesktopDashboard(result.get())
                        if source == .desktop { await load(.desktop) }
                        else { source = .desktop }
                    } catch { problem = error.localizedDescription }
                }
            }
            .alert("Dashboard", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(problem ?? "") }
        }
    }

    private func previewChoices(in report: Report) {
        guard let snapshot = store.dashboard.desktop else { return }
        let archive = store.dashboard
        let payload = report.payload
        Task {
            isImporting = true
            defer { isImporting = false }
            do {
                let matches = try await Task.detached(priority: .userInitiated) {
                    try archive.deviceEdits.reviewedMatches(from: snapshot, edits: archive.desktopEdits, in: payload)
                }.value
                guard report.key == reportKey, snapshot.generatedAt == store.dashboard.desktop?.generatedAt else {
                    throw DashboardError.missingTransaction
                }
                if matches.isEmpty {
                    problem = "No additional manual categories matched a single on-device transaction."
                } else {
                    categoryCopy = matches
                }
            } catch { problem = error.localizedDescription }
        }
    }

    private func replaceRules(_ library: MerchantLibrary?) {
        do { try store.replaceMerchantLibrary(library) }
        catch { problem = error.localizedDescription }
    }

    private func load(_ selectedSource: Source) async {
        let key = reportKey
        let isDesktop = selectedSource == .desktop
        let isSample = store.sample != nil
        let ledger = store.sample ?? store.ledger
        let snapshot = store.dashboard.desktop
        let library = isSample ? nil : store.dashboard.merchantLibrary
        let edits = isDesktop ? store.dashboard.desktopEdits : isSample ? sampleEdits : store.dashboard.deviceEdits
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                let payload = try (isDesktop ? snapshot : nil) ?? DashboardPayload.local(ledger, sample: isSample, library: library)
                guard let template = Bundle.main.url(forResource: "dashboard_template", withExtension: "html"),
                      let plotly = Bundle.main.url(forResource: "plotly.min", withExtension: "js") else {
                    throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "The dashboard resources are missing. Rebuild the iOS app."])
                }
                let html = try payload.html(
                    template: String(contentsOf: template, encoding: .utf8),
                    plotly: String(contentsOf: plotly, encoding: .utf8),
                    edits: edits,
                    nonce: UUID().uuidString,
                    subtitle: isDesktop ? "Desktop snapshot · On this device" : isSample ? "Sample statements" : "On-device ledger"
                )
                return Report(html: html, payload: payload, key: key)
            }.value
            guard !Task.isCancelled, source == selectedSource else { return }
            report = result
        } catch {
            guard !Task.isCancelled, source == selectedSource else { return }
            problem = error.localizedDescription
        }
    }
}

private struct DashboardWebView: UIViewRepresentable {
    let html: String
    let currencyScript: String
    let pickStatements: (() -> Void)?
    let save: ([String], String, Bool, Bool) throws -> DashboardEdits.Change

    func makeCoordinator() -> Coordinator { Coordinator(save: save) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addScriptMessageHandler(
            context.coordinator, contentWorld: .page, name: "monthlyLedgerDashboard"
        )
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.scrollView.keyboardDismissMode = .interactive
        context.coordinator.web = web
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.pickStatements = pickStatements
        context.coordinator.save = save
        let changed = context.coordinator.script != currencyScript
        context.coordinator.script = currencyScript
        guard context.coordinator.currentHTML != html else {
            if changed && !web.isLoading { web.evaluateJavaScript(currencyScript) }
            return
        }
        let controller = web.configuration.userContentController
        controller.removeAllUserScripts()
        if pickStatements != nil {
            controller.addUserScript(WKUserScript(source: "window.canImportStatements=true",
                                                 injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        controller.addUserScript(WKUserScript(source: currencyScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        context.coordinator.currentHTML = html
        web.loadHTMLString(html, baseURL: nil)
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.stopLoading()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "monthlyLedgerDashboard", contentWorld: .page)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
        var pickStatements: (() -> Void)?
        var save: ([String], String, Bool, Bool) throws -> DashboardEdits.Change
        var script = ""
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript(script)
        }
        var currentHTML: String?
        weak var web: WKWebView?

        init(save: @escaping ([String], String, Bool, Bool) throws -> DashboardEdits.Change) {
            self.save = save
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url?.absoluteString ?? ""
            decisionHandler(url == "about:blank" || url.hasPrefix("about:blank#") ? .allow : .cancel)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                                   replyHandler: @escaping (Any?, String?) -> Void) {
            guard message.frameInfo.isMainFrame, let message = message.body as? [String: Any],
                  let action = message["action"] as? String else {
                replyHandler(nil, "Invalid dashboard action.")
                return
            }
            do {
                switch action {
                case "category":
                    guard let id = message["transaction_id"] as? String, let category = message["category"] as? String else {
                        throw DashboardError.missingTransaction
                    }
                    let merchant = (message["apply_to_merchant"] as? Bool) == true
                    let ids = message["selected_expenses"] as? [String] ?? [id]
                    guard ids.first == id else { throw DashboardError.missingTransaction }
                    let result = try save(ids, category, merchant, (message["apply_to_future"] as? Bool) == true)
                    replyHandler([
                        "ok": true, "updated_transaction_ids": result.ids, "updated_count": result.ids.count,
                        "apply_to_merchant": merchant, "apply_to_future": result.futureRuleSaved
                    ], nil)
                case "importStatements":
                    guard let pickStatements else { return replyHandler(nil, "Open the device ledger first.") }
                    pickStatements()
                    replyHandler(true, nil)
                case "export":
                    guard let name = message["name"] as? String, let csv = message["csv"] as? String,
                          name.range(of: #"^(transactions|income_statement)[_a-z0-9-]*\.csv$"#, options: .regularExpression) != nil,
                          csv.utf8.count <= DashboardPayload.maxBytes else { throw DashboardError.invalidExport }
                    try share(csv, name: name)
                    replyHandler(true, nil)
                case "print":
                    guard let web else { throw DashboardError.invalidExport }
                    let printer = UIPrintInteractionController.shared
                    printer.printFormatter = web.viewPrintFormatter()
                    let info = UIPrintInfo(dictionary: nil)
                    info.jobName = "Bank Statement Dashboard"
                    printer.printInfo = info
                    printer.present(animated: true)
                    replyHandler(true, nil)
                default:
                    replyHandler(nil, "Unknown dashboard action.")
                }
            } catch {
                replyHandler(nil, error.localizedDescription)
            }
        }

        private func share(_ csv: String, name: String) throws {
            guard let web, var presenter = web.window?.rootViewController else { throw DashboardError.invalidExport }
            while let top = presenter.presentedViewController { presenter = top }
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appending(path: name)
            do { try Data(csv.utf8).write(to: file, options: [.atomic, .completeFileProtection]) }
            catch {
                try? FileManager.default.removeItem(at: directory)
                throw error
            }
            let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
            share.popoverPresentationController?.sourceView = web
            share.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: directory) }
            presenter.present(share, animated: true)
        }
    }
}
