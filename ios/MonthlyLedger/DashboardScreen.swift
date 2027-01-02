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
    @State private var addingHolding = false
    @State private var pickingBrokerage = false
    @State private var portfolioRevision = 0
    @State private var isPickingFiles = false
    @State private var isPickingFolder = false
    @State private var recovery = false
    @State private var managingPasswords = false
    @State private var showingReview = false
    @State private var savingReview = false
    @State private var tabSelection = 0
    @State private var changedCategories = false
    @State private var source: Source
    @State private var report: Report?
    @State private var isPickingRules = false
    @State private var proposedRules: MerchantLibrary?
    @State private var confirmingRemoval = false
    @State private var categoryCopy: [String: String]?
    @State private var isImporting = false
    @State private var problem: String?
    @AppStorage("ledger.displayCurrency") private var displayCode = "AUD"
    @State private var rates = CurrencyPicker.cached()
    @State private var showingCurrency = false
    @State private var page = ReportPage.overview
    @State private var panel: Panel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum ReportPage: String {
        case overview, accounts
        case wealth = "net-worth"
        case income = "income-statement"
        case transactions = "transactionSection"
    }

    private enum Panel { case settings, statements, review }

    private var activeCode: String {
        DisplayRates.codes.contains(displayCode) ? displayCode : "AUD"
    }

    private var currencyScript: String {
        guard activeCode != "AUD" else {
            return "setDisplayLabel('AUD',''); setLedgerCurrency('AUD', 1n, 1n)"
        }
        guard let rates, let (quote, aud) = rates.ratio(activeCode) else {
            return "setDisplayLabel('AUD','Rate unavailable · showing AUD'); setLedgerCurrency('AUD', 1n, 1n)"
        }
        let stale = (rates.age(Date()) ?? 5) > 4 ? "Stale rate · " : ""
        let message = stale + "Frankfurter · " + rates.date + " · all periods"
        return "setDisplayLabel('\(activeCode)','\(message)'); setLedgerCurrency('\(activeCode)', \(quote)n, \(aud)n)"
    }

    @StateObject private var advice = ReviewAdviceStore()
    @State private var sampleEdits = DashboardEdits()

    @State private var showingGuide: Bool
    @State private var choosingStatements = false

    private static let guideKey: String = {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-WelcomeFixture") {
            return "ledger.guide." + (ProcessInfo.processInfo.environment["ManualFixtureID"] ?? UUID().uuidString)
        }
        #endif
        return "ledger.guide.completed"
    }()

    private static func needsGuide(_ store: LedgerStore) -> Bool {
        #if targetEnvironment(simulator)
        // Older synthetic journeys start on the post-skip dashboard.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains(where: { $0.hasSuffix("Fixture") }) && !arguments.contains("-WelcomeFixture") {
            return false
        }
        #endif
        return !UserDefaults.standard.bool(forKey: guideKey) && store.archive.isEmpty &&
            store.storageError == nil && store.dashboardStorageError == nil
    }

    private func finishGuide() {
        UserDefaults.standard.set(true, forKey: Self.guideKey)
        showingGuide = false
    }

    init(store: LedgerStore) {
        _showingGuide = State(initialValue: Self.needsGuide(store))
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
        return store.hasStatements || page == .wealth || store.dashboard.brokerageOverlay != nil ? .device(store.ledgerRevision) : .empty
    }

    @ViewBuilder
    private var importActions: some View {
        Group {
            Button { isPickingFiles = true } label: {
                Label("Import PDFs", systemImage: "doc.badge.plus")
            }.accessibilityIdentifier("statements.pdf")
            Button { isPickingFolder = true } label: {
                Label("Import folder", systemImage: "folder.badge.plus")
            }
        }
        .disabled(store.isImporting || store.storageError != nil)
        Button { store.presentingResults = true } label: {
            Label("Import results", systemImage: "checklist")
        }
    }

    private var importButton: some View {
        Button("Import statements") { choosingStatements = true }
            .buttonStyle(.borderedProminent)
            .disabled(store.isImporting || store.storageError != nil)
            .confirmationDialog("Import statements", isPresented: $choosingStatements) {
                Button("Import PDFs") { isPickingFiles = true }
                Button("Import folder") { isPickingFolder = true }
                Button("Cancel", role: .cancel) {}
            }
    }

    private var guide: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 48)).foregroundStyle(.tint).accessibilityHidden(true)
                Text("Welcome to Monthly Ledger")
                    .font(.largeTitle.bold()).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 18) {
                    Label("Import statement PDFs or a folder from Files.", systemImage: "doc.badge.plus")
                    Label("Monthly Ledger automatically organises transactions by account and category.", systemImage: "tray.full")
                    Label("See your income, spending and balances in Overview.", systemImage: "chart.pie")
                }
                .labelStyle(.titleAndIcon)
                .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 12) {
                    importButton
                    Button("Try sample data") {
                        if store.sample == nil { store.showSample() }
                        guard store.sample != nil else { return }
                        source = .device
                        finishGuide()
                        select(.overview)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        finishGuide()
                        select(.overview)
                    } label: {
                        Text("Skip").frame(minWidth: 64, minHeight: 44).contentShape(Rectangle())
                    }
                }
                .controlSize(.large)
                .disabled(store.isImporting)
            }
            .frame(maxWidth: 440)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .tint(Color(red: 0.08, green: 0.38, blue: 0.29))
    }

    private var settings: some View {
        List {
            Section("Dashboard") {
                Button { showingGuide = true } label: {
                    Label("Welcome guide", systemImage: "book")
                }
                if store.dashboard.desktop != nil {
                    Picker("Report source", selection: $source) {
                        ForEach(Source.allCases) { source in Text(source.rawValue).tag(source) }
                    }
                }
                if source == .device && !(store.sample ?? store.ledger).statements.isEmpty {
                    Button { showingReview = true } label: {
                        Label("Monthly review", systemImage: "calendar")
                    }
                }
                Button { showingCurrency = true } label: {
                    Label("Display currency · " + activeCode, systemImage: "globe")
                }
                if store.sample != nil {
                    Button("Exit sample") {
                        store.hideSample()
                        select(.overview)
                    }
                }
            }
            Section("Privacy") {
                Button { managingPasswords = true } label: {
                    Label("Saved PDF passwords", systemImage: "key")
                }
            }
            if source == .device && store.sample == nil {
                Section("Merchant rules") {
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
            }
        }
    }

    private var statements: some View {
        List {
            Section("Bank statements") { importActions }
            Section("Portfolio") {
                if store.sample == nil && source == .device {
                    Group {
                        Button { addingHolding = true } label: {
                            Label("Add holding", systemImage: "plus.circle")
                        }
                        Button { chooseBrokerage() } label: {
                            Label("Import brokerage statement", systemImage: "doc.badge.plus")
                        }
                    }
                    .disabled(store.isImporting || store.storageError != nil || store.dashboardStorageError != nil)
                    DisclosureGroup("Supported PDF and CSV formats") {
                        Text("IBKR USD MTM summary or Betashares Direct AUD statement PDF. For CSV use this exact header and one row per listing, repeating cash and total. Use IBKR or Betashares, no quotes or thousands separators.")
                        Text(BrokerageCSV.header + "\n" + BrokerageCSV.example).font(.caption.monospaced()).textSelection(.enabled)
                    }
                    Text(StatementValuations.fxNote(rates)).font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Switch to the on-device ledger in Settings to add holdings or import brokerage statements.")
                }
            }
            if store.sample == nil {
                Button("Manage bank statements & backups") { recovery = true }
            }
            if report?.key == reportKey {
                Section("Reports") {
                    Button { select(.income) } label: {
                        Label("Income statement", systemImage: "doc.text")
                    }
                    Button { select(.transactions) } label: {
                        Label("Transactions", systemImage: "list.bullet.rectangle")
                    }
                    Button { select(.accounts) } label: {
                        Label("Accounts & reconciliation", systemImage: "checkmark.seal")
                    }
                }
            }
        }
        .disabled(isImporting)
    }

    private func chooseBrokerage() {
        #if targetEnvironment(simulator)
        if let folder = LedgerStore.manualFixture, ProcessInfo.processInfo.arguments.contains("-BrokerCSVFixture") {
            let file = folder.appendingPathComponent("Synthetic.csv")
            do {
                try (BrokerageCSV.header + "\n" + BrokerageCSV.example).write(to: file, atomically: true, encoding: .utf8)
                Task { await store.importBrokerage(file) }
            } catch { problem = error.localizedDescription }
            return
        }
        #endif
        pickingBrokerage = true
    }

    private func select(_ destination: ReportPage) {
        tabSelection += 1
        page = destination
        panel = nil
    }

    private var navigation: some View {
        HStack(spacing: 0) {
            destination("Overview", "chart.bar.fill", panel == nil && page == .overview) {
                select(.overview)
            }
            destination("Wealth", "chart.pie.fill", panel == nil && page == .wealth) {
                select(.wealth)
            }.disabled(reportKey != .empty && report?.key != reportKey)
            destination("Accounts", "building.columns.fill", panel == nil && page == .accounts) {
                select(.accounts)
            }.disabled(report?.key != reportKey)
            destination("Data Input", "doc.on.doc.fill",
                        panel == .statements || (panel == nil && [.income, .transactions].contains(page))) {
                panel = .statements
            }
            destination("Review", "checklist", panel == .review) {
                panel = .review
            }.disabled(report?.key != reportKey)
            destination("Settings", "gearshape.fill", panel == .settings) {
                panel = .settings
            }
        }
        .padding(.vertical, 4)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
        .disabled(isImporting)
    }

    private func destination(_ name: String, _ icon: String, _ selected: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium))
                Text(name).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.74)
            }
            .dynamicTypeSize(...DynamicTypeSize.large)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(selected ? Color(uiColor: .label) : .secondary)
            .background(selected ? Color.mint.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(name, systemImage: icon) }
        .buttonStyle(.borderless)
    }

    @ViewBuilder private var dashboard: some View {
        if reportKey == .empty {
            ScrollView {
                VStack(spacing: 18) {
                    Label("Monthly Ledger", systemImage: "chart.bar.xaxis")
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Import statements or add a holding to get started.")
                    importButton
                    Button("Open Data Input") { panel = .statements }
                    Button("Explore sample") { store.showSample() }
                }
                .multilineTextAlignment(.center)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .padding(24)
            }
            .defaultScrollAnchor(.center)
        } else if let report, report.key == reportKey {
            DashboardWebView(html: report.html, currencyScript: currencyScript,
                             page: page.rawValue, selection: tabSelection, covered: panel != nil,
                             showCurrency: { showingCurrency = true },
                             didNavigate: { id in
                                 if let destination = ReportPage(rawValue: id) { page = destination }
                             },
                             brokerage: report.isDesktop || store.sample != nil ? nil : { value in
                                 guard store.sample == nil, value == nil else { throw DashboardError.invalidExport }
                                 return try store.updateBrokerageOverlay(nil)
                             },
                             openDataInput: { panel = .statements },
                             pickStatements: report.isDesktop || store.sample != nil ? nil : { panel = .statements }) { ids, category, merchant, future in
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
            .id(portfolioRevision)

        } else if problem != nil {
            ContentUnavailableView("Dashboard unavailable", systemImage: "chart.bar.xaxis",
                                   description: Text("Try opening the dashboard again."))
        } else {
            ProgressView("Preparing dashboard…").frame(maxHeight: .infinity)
        }
    }

    private var panelTransition: AnyTransition {
        reduceMotion ? .identity : .offset(x: 108).combined(with: .opacity)
    }

    @ViewBuilder private var reviewRoot: some View {
        if let report, report.key == reportKey {
            let isSample = report.key == .sample
            let edits = report.isDesktop ? store.dashboard.desktopEdits :
                isSample ? sampleEdits : store.dashboard.deviceEdits
            CategoryReviewScreen(payload: report.payload, initial: edits, saving: $savingReview, onDashboard: { select(.overview) }) { expected, updated in
                let current = report.isDesktop ? store.dashboard.desktopEdits :
                    isSample ? sampleEdits : store.dashboard.deviceEdits
                guard expected == current, !report.isDesktop || report.payload.generatedAt == store.dashboard.desktop?.generatedAt else { throw DashboardError.missingTransaction }
                guard report.key == reportKey else { throw DashboardError.missingTransaction }
                if isSample {
                    sampleEdits = updated
                    #if targetEnvironment(simulator)
                    if ProcessInfo.processInfo.arguments.contains("-WorldwideFixture") {
                        UserDefaults.standard.set(try JSONEncoder().encode(updated), forKey: "synthetic.review.fixture")
                    }
                    #endif
                }
                else { try store.saveCategoryReview(updated, desktop: report.isDesktop) }
                changedCategories = true
            }
            .environmentObject(advice)
            .environment(\.displayMoney, DisplayMoney(code: displayCode, table: rates))
        }
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            if let error = store.storageError ?? store.dashboardStorageError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .padding()
            }
            ZStack {
                if panel == nil || reportKey != .empty {
                    dashboard
                        .opacity(panel == nil ? 1 : 0)
                        .accessibilityHidden(panel != nil)
                        .allowsHitTesting(panel == nil)
                }
                if panel == .review {
                    reviewRoot
                        .transition(panelTransition)
                } else if let panel {
                    VStack(spacing: 0) {
                        Text(panel == .settings ? "Settings" : "Data Input")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20).padding(.top, 12)
                        switch panel {
                        case .settings: settings
                        case .statements: statements
                        case .review: EmptyView()
                        }
                    }
                    .background(Color(uiColor: .systemGroupedBackground))
                    .transition(panelTransition)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.42), value: panel)
            navigation.disabled(savingReview)
        }
    }

    var body: some View {
        Group {
            Group {
                if showingGuide { guide } else { workspace }
            }
            .onChange(of: store.importResults.filter { $0.status == .imported }.map(\.id)) { previous, current in
                if showingGuide && !Set(current).isSubset(of: previous) { finishGuide() }
            }
            .sheet(isPresented: $recovery) { BankRecovery(store: store) }
            .sheet(isPresented: $showingCurrency) {
                CurrencyPicker(code: $displayCode, table: $rates)
            }
            .onChange(of: panel) { previous, current in
                if previous == .review, current != .review, changedCategories {
                    changedCategories = false
                    Task { await load(source) }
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
                switch reportKey {
                case .device: advice.reset(scope: "device")
                case .desktop: advice.reset(scope: "desktop")
                default: advice.reset()
                }
                // Avoid rebuilding the web report for each PDF in a batch.
                if reportKey == .importing { return }
                if page != .wealth { page = .overview }
                report = nil
                if reportKey != .empty { await load(source) }
            }
            .onChange(of: rates) { _, _ in
                if source == .device, store.sample == nil, !store.ledger.brokerageStatements.isEmpty {
                    Task { await load(.device) }
                }
            }
            .onChange(of: source) { _, _ in select(.overview) }
            .onChange(of: store.ledgerRevision) { _, _ in source = .device }
            .onChange(of: store.sample != nil) { _, _ in
                sampleEdits = DashboardEdits()
                #if targetEnvironment(simulator)
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-WorldwideFixture") {
                    if args.contains("-ResetWorld") { UserDefaults.standard.removeObject(forKey: "synthetic.review.fixture") }
                    if let data = UserDefaults.standard.data(forKey: "synthetic.review.fixture"),
                       let restored = try? JSONDecoder().decode(DashboardEdits.self, from: data) {
                        sampleEdits = restored
                    }
                }
                #endif
            }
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
            .sheet(isPresented: $addingHolding, onDismiss: { portfolioRevision += 1 }) {
                ManualPortfolio(store: store, rates: rates)
            }
            .fileImporter(isPresented: $pickingBrokerage, allowedContentTypes: [.pdf, .commaSeparatedText]) { result in
                switch result {
                case .success(let file): Task { await store.importBrokerage(file) }
                case .failure(let error): store.reportPickerFailure(error)
                }
            }
            .sheet(isPresented: $store.presentingResults) {
                ImportReportScreen(store: store) {
                    finishGuide()
                    store.hideSample()
                    source = .device
                    select(.overview)
                }
            }
            .sheet(isPresented: $managingPasswords) { SavedPasswordsScreen() }
            .task { await store.drainInbox() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await store.drainInbox() } }
            }
            .onOpenURL { url in
                guard url.isFileURL, url.pathExtension.lowercased() == "pdf" else { return }
                Task { await store.importFiles([url]) }
            }
            .fileImporter(isPresented: $isPickingRules, allowedContentTypes: [.json]) { result in
                Task {
                    do { proposedRules = try await store.readMerchantLibrary(result.get()) }
                    catch { problem = error.localizedDescription }
                }
            }
            .confirmationDialog("Apply desktop rules to all device accounts?",
                                isPresented: Binding(get: { proposedRules != nil }, set: { if !$0 { proposedRules = nil } }),
                                titleVisibility: .visible, presenting: proposedRules) { rules in
                if rules.overrideCount > 0 {
                    Button("Suggest \(rules.overrideCount) saved choices") {
                        replaceRules(rules.overridesOnly)
                    }
                }
                if rules.aliasCount > 0 {
                    Button("Also apply \(rules.aliasCount) aliases automatically") {
                        replaceRules(rules.expensesOnly)
                    }
                }
                if rules.salaryCount > 0 {
                    Button("Apply all including \(rules.salaryCount) salary payer rule(s)") {
                        replaceRules(rules)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { rules in
                Text((rules.salaryCount > 0 ? "Salary rules count matching unresolved credits as income. " : "") + "Saved choices appear as suggestions for review. Aliases can categorise matching expenses automatically. This replaces the previous import and keeps your corrections and account rules.")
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
        let fx = rates
        let library = isSample ? nil : store.dashboard.merchantLibrary
        let edits = isDesktop ? store.dashboard.desktopEdits : isSample ? sampleEdits : store.dashboard.deviceEdits
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                let payload = try (isDesktop ? snapshot : nil) ?? DashboardPayload.local(ledger, sample: isSample, library: library, displayRates: fx)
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
    let page: String
    let selection: Int
    let covered: Bool
    let showCurrency: () -> Void
    let didNavigate: (String) -> Void
    let brokerage: ((String?) throws -> String)?
    let openDataInput: () -> Void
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
        web.accessibilityElementsHidden = covered
        // WKWebView exposes its remote accessibility tree even behind a SwiftUI panel.
        if context.coordinator.covered != covered {
            context.coordinator.covered = covered
            if !web.isLoading { web.evaluateJavaScript(context.coordinator.coverScript) }
        }
        context.coordinator.showCurrency = showCurrency
        context.coordinator.didNavigate = didNavigate
        let moved = context.coordinator.selection != selection
        context.coordinator.selection = selection
        context.coordinator.page = page
        context.coordinator.brokerage = brokerage
        context.coordinator.openDataInput = openDataInput
        context.coordinator.pickStatements = pickStatements
        context.coordinator.save = save
        let changed = context.coordinator.script != currencyScript
        context.coordinator.script = currencyScript
        guard context.coordinator.currentHTML != html else {
            if moved && !web.isLoading { web.evaluateJavaScript(context.coordinator.pageScript) }
            if changed && !web.isLoading { web.evaluateJavaScript(currencyScript) }
            return
        }
        let controller = web.configuration.userContentController
        controller.removeAllUserScripts()
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-CoverageFixture"),
           let json = ProcessInfo.processInfo.environment["SamplePortfolio"],
           let data = json.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let encoded = try? JSONSerialization.data(withJSONObject: object),
           let literal = String(data: encoded, encoding: .utf8) {
            let script = """
            if (statements.some(s=>s.account==='Sample bank')) {
              const fixture=\(literal);
              if(fixture.accounts) {
                brokeragePreview(fixture,[]);
                drawAllocation(drawWealth(fixture));
              } else {
                netWorth.investmentStatements=fixture.periods;
                netWorth.holdings=fixture.holdings;
                drawAllocation(drawWealth(null));
              }
            }
            """
            controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        #endif
        if pickStatements != nil {
            let flags = "window.canImportStatements=true"
            controller.addUserScript(WKUserScript(source: flags,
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
        var openDataInput: (() -> Void)?
        var pickStatements: (() -> Void)?
        var brokerage: ((String?) throws -> String)?
        var save: ([String], String, Bool, Bool) throws -> DashboardEdits.Change
        var showCurrency: (() -> Void)?
        var didNavigate: ((String) -> Void)?
        var covered = false
        var coverScript: String { "document.body.inert = \(covered)" }
        var selection = 0
        var page = "overview"
        var pageScript: String { "selectLedgerPage('\(page)')" }
        var script = ""
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript(script + "; " + pageScript + "; " + coverScript)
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
                case "brokerage":
                    guard let brokerage else { return replyHandler(nil, "Open the device ledger first.") }
                    replyHandler(try brokerage(message["value"] as? String), nil)
                case "displayCurrency":
                    showCurrency?()
                    replyHandler(true, nil)
                case "section":
                    if let id = message["id"] as? String { didNavigate?(id) }
                    replyHandler(true, nil)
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
                case "openDataInput":
                    openDataInput?()
                    replyHandler(true, nil)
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

struct BankFile: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { throw ImportError.unreadable }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private struct BankRecovery: View {
    @ObservedObject var store: LedgerStore
    @Environment(\.dismiss) var dismiss
    @State private var portable: PortableRecovery.Mode?
    @State private var removing: Statement?
    @State private var backup: Ledger?
    @State private var revision = 0
    @State private var file: BankFile?
    @State private var exporting = false
    @State private var importing = false
    @State private var message = ""

    private func perform(_ work: () throws -> Void) {
        do { try work() }
        catch { message = "Could not complete this action. Check the backup, unlock the device and check for overlapping or unchanged periods." }
    }

    private func preview(_ url: URL?) {
        backup = nil
        message = ""
        perform {
            backup = try store.previewRecovery(url)
            revision = store.ledgerRevision
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Portable backup") {
                    Button("Create portable backup") { portable = .create }
                        .disabled(store.archive.isEmpty)
                    Button("Restore portable backup") { portable = .restore }
                }
                .disabled(!store.recoveryAvailable)
                Section("Same-install recovery") {
                    Text("These bank exports work only in this installation. Use a portable backup before changing phones or reinstalling. Bank recovery adds missing periods only.")
                    Button("Export for this installation only") {
                        perform { file = BankFile(try store.bankBackup()); exporting = true }
                    }.disabled(store.ledger.statements.isEmpty)
                    Button("Preview older bank backup") { importing = true }
                    Button("Preview last removal") { preview(nil) }
                    if let backup {
                        let missing = backup.statements.filter { !store.ledger.statements.contains($0) }
                        ForEach(missing) { s in
                            Text("\(s.accountLabel) · \(s.start) – \(s.end) · \(s.transactions.count) transactions")
                        }
                        Button("Restore \(missing.count) missing periods") {
                            perform { try store.restoreMissing(backup, revision: revision); dismiss() }
                        }.disabled(revision != store.ledgerRevision)
                    }
                    if !message.isEmpty { Text(message) }
                }
                Section("Remove or correct a bank statement") {
                    ForEach(store.ledger.statements) { s in
                        let ambiguous = store.ledger.statements.filter { $0.accountLabel == s.accountLabel && $0.start == s.start && $0.end == s.end }.count > 1
                        Button("\(s.accountLabel) · \(s.start) – \(s.end)" + (ambiguous ? " · Ambiguous account" : "")) { removing = s }
                            .disabled(ambiguous)
                    }
                }
            }
            .disabled(store.isImporting || store.storageError != nil)
            .sheet(item: $portable) { mode in
                PortableRecovery(store: store, mode: mode) { dismiss() }
            }
            .navigationTitle("Bank statements")
            .toolbar { Button("Done") { dismiss() } }
            .confirmationDialog("Remove bank period?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { s in
                Button("Remove period", role: .destructive) {
                    perform { try store.removePeriod(s); backup = nil; message = "Period removed. Import a corrected PDF or preview last removal." }
                }
            } message: { s in
                Text("\(s.accountLabel) · \(s.start) – \(s.end)\nRemoves \(s.transactions.count) transactions and period balances. Other statements and rules stay. This replaces the previous undo backup.")
            }
            .fileExporter(isPresented: $exporting, document: file, contentType: .data, defaultFilename: "Ledger.bank") { result in
                file = nil
                if case .failure = result { message = "Export failed." }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
                if case .success(let url) = result { preview(url) }
            }
        }
    }
}
