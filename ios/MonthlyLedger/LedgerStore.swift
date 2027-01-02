import Foundation
import PDFKit
import CryptoKit

@MainActor
final class LedgerStore: ObservableObject {
    @Published private(set) var ledger = Ledger()
    private(set) var ledgerRevision = 0
    var hasStatements: Bool { !ledger.statements.isEmpty || !ledger.brokerageStatements.isEmpty }

    @Published private(set) var sample: Ledger?
    @Published private(set) var importResults: [ImportOutcome] = []
    @Published private(set) var progress: Double = 0
    @Published private(set) var batchLabel = ""
    @Published var presentingResults = false
    struct ScanReview {
        let document: ImportedStatement
        let digest: String
        let pages: [Int]
        let accountCheck: SemanticStatement.AccountCheck?
        let password: String?
    }
    private var scanReviews: [String: ScanReview] = [:]

    func scanSource(_ result: ImportOutcome) -> (PDFDocument, ScanReview)? {
        guard let review = scanReviews[result.id], let url = result.job?.queued?.url,
              let data = try? Data(contentsOf: url), data.count <= StatementImporter.maxBytes,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == review.digest,
              let pdf = PDFDocument(data: data) else { return nil }
        if pdf.isLocked {
            let candidates = review.password.map { [$0] } ?? ((try? StatementPasswords.candidates()) ?? [])
            guard candidates.contains(where: { pdf.unlock(withPassword: $0) }), !pdf.isLocked else { return nil }
        }
        guard pdf.pageCount > 0 else { return nil }
        return (pdf, review)
    }
    private var waitingForInbox = false
    private var scheduled: [([URL], Bool)] = []

    @Published private(set) var isImporting = false
    @Published private(set) var storageError: String?
    @Published private(set) var dashboard = DashboardArchive()
    @Published private(set) var dashboardStorageError: String?

    private var combinedURL: URL?
    var archive: LedgerArchive { LedgerArchive(ledger: ledger, dashboard: dashboard) }

    enum Status: String {
        case preview = "Check brokerage", imported = "Imported", duplicate = "Skipped", locked = "Locked", review = "Review", scan = "Check scan"
        var needsAttention: Bool { self != .imported && self != .duplicate }
    }

    struct ImportOutcome: Identifiable {
        let id: String
        let file: String
        let message: String
        let status: Status
        let job: ImportEngine.Job?

        var cleanupPending: Bool { !status.needsAttention && job?.queued != nil }
        var needsAttention: Bool { status.needsAttention || cleanupPending }

        init(file: String, message: String, status: Status = .review, job: ImportEngine.Job? = nil) {
            id = job?.id ?? UUID().uuidString
            self.file = file
            self.message = message
            self.status = status
            self.job = job
        }
    }

    init() {
        do {
            let url = try Self.protectedFile("Recovered.json")
            do {
                let restored = try LedgerArchive.load(from: url)
                combinedURL = url
                ledger = restored.ledger
                dashboard = restored.dashboard
                return
            } catch CocoaError.fileReadNoSuchFile {
                // Pre-recovery installations still use separate files.
            }
            #if targetEnvironment(simulator)
            if Self.manualFixture != nil, ProcessInfo.processInfo.arguments.contains("-PortableSeed") {
                let seed = try LedgerArchive.syntheticRecovery()
                ledger = seed.ledger
                dashboard = seed.dashboard
                return
            }
            #endif
        } catch {
            storageError = "The recovered ledger could not be opened. Existing records have been kept."
            dashboardStorageError = storageError
            return
        }
        do {
            let file = try Self.protectedFile("Ledger.json")
            ledger = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            // No ledger yet.
        } catch {
            storageError = "The ledger could not be opened. Existing records have been kept."
        }
        do {
            let file = try Self.protectedFile("Dashboard.json")
            dashboard = try JSONDecoder().decode(DashboardArchive.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            // No dashboard yet.
        } catch {
            dashboardStorageError = "Saved dashboard data could not be opened. Existing records have been kept."
        }
    }

    func showSample() {
        do {
            var example = Ledger()
            _ = try example.add(StatementImporter.read(ExampleStatement.pdf()))
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-WorldwideFixture") {
                let stemFixture = ProcessInfo.processInfo.arguments.contains("-StemFixture")
                let kinds = ["Cinema","Bakery","Restaurant","Hotel","Cafe","Pharmacy"]
                var names = (0..<1002).map { index -> String in
                    let letters = [index / 676, index / 26 % 26, index % 26].map { String(UnicodeScalar(97 + $0)!) }.joined()
                    return "Aurora" + letters + " " + kinds[index % kinds.count]
                }
                names += [names[0], "Jane Citizen", "Private Person", "Transfer Jane", "KFC refund"]
                if stemFixture { names = ["Eurostar Ltd", "Trenitalia Ltd"] }
                let rows = names.enumerated().map { index, merchant in
                    Transaction(date: String(format: "2026-03-%02d", index / 40 + 1), description: merchant,
                                cents: -100, balanceCents: 200_000 - Int64(index + 1) * 100)
                }
                example = Ledger()
                _ = try example.add(Statement(accountID: "Example", accountLabel: "Sample card", start: "2026-03-01",
                                              end: "2026-03-31", openingCents: 200_000,
                                              closingCents: 200_000 - Int64(names.count) * 100, transactions: rows))
            }
            if ProcessInfo.processInfo.arguments.contains("-AllAdviceFixture") {
                let publicNames = ["KFC","Hoyts","SkyBus","Decathlon","Bunnings","Klook","Opal","Breadtop","Miniso",
                                   "Amcal","Big W","Kmart","Telstra","Optus","IKEA","Myer","Netflix"]
                let names = publicNames + (0..<1145).map { "Private Example X" + String($0, radix: 26) }
                let rows = names.enumerated().map { index, merchant in
                    Transaction(date: String(format: "2026-03-%02d", index / 40 + 1), description: merchant,
                                cents: -100, balanceCents: 200_000 - Int64(index + 1) * 100)
                }
                example = Ledger()
                _ = try example.add(Statement(accountID: "Example", accountLabel: "Sample card", start: "2026-03-01",
                                              end: "2026-03-31", openingCents: 200_000,
                                              closingCents: 83_800, transactions: rows))
            }
            if ProcessInfo.processInfo.arguments.contains("-GroupedReviewFixture") {
                // Sample-only queue for regression testing mixed and repeated expenses.
                var balance: Int64 = 200_000
                let milestone = ProcessInfo.processInfo.arguments.contains("-MilestoneFixture")
                let names = ["SkyBus", "KFC", "Decathlon", "Bunnings", "Hungry Jacks", "Klook", "Opal", "Wilson Parking",
                             "Breadtop", "Miniso", "Sushi Hub", "Dominos", "Jetstar", "Amcal", "Big W", "Hoyts"]
                let bulk = ProcessInfo.processInfo.arguments.contains("-AdviceFixture")
                let large = ProcessInfo.processInfo.arguments.contains("-LargeAdviceFixture")
                let businesses = Array(TransactionClassifier.publicBusinessNames.prefix(80))
                let count = large ? businesses.count : (bulk ? 20 : (milestone ? 101 : 22))
                let rows = (1...count).map { day in
                    let merchant = large ? businesses[day - 1] : bulk ? names[(day - 1) % names.count] : milestone ? (day <= 100 ? "Woolworths" : "Yarra Studio") :
                        (day <= 18 ? "Woolworths" : day <= 21 ? "Yarra Studio" : "Zephyr Books")
                    let cents = -Int64(milestone ? 500 + day : 850 + day * 121)
                    balance += cents
                    return Transaction(date: String(format: "2026-03-%02d", (milestone || large) ? (day + 3) / 4 : day), description: merchant,
                                       cents: cents, balanceCents: balance)
                }
                example = Ledger()
                _ = try example.add(Statement(accountID: "Example", accountLabel: "Sample card", start: "2026-03-01",
                                              end: "2026-03-31", openingCents: 200_000,
                                              closingCents: balance, transactions: rows))
            }
            if ProcessInfo.processInfo.arguments.contains("-PartialFlowFixture") {
                example = Ledger()
                for name in ["Second", "Third"] {
                    _ = try example.add(Statement(accountID: name, accountLabel: name, start: "2025-07-29",
                                                  end: "2026-07-31", openingCents: 100, closingCents: 100, transactions: []))
                }
                var balance: Int64 = 100_000
                var rows = [Transaction]()
                for month in 7...12 {
                    let day = String(format: "2026-%02d-10", month)
                    if month != 9 {
                        balance += 10_000
                        rows.append(Transaction(date: day, description: "Salary deposit", cents: 10_000, balanceCents: balance))
                    }
                    let cost = Int64(month * 1000)
                    balance -= cost
                    rows.append(Transaction(date: day, description: "Woolworths", cents: -cost, balanceCents: balance))
                }
                _ = try example.add(Statement(accountID: "First", accountLabel: "First", start: "2025-07-29",
                                              end: "2026-12-29", openingCents: 100_000, closingCents: balance, transactions: rows))
            }
            if ProcessInfo.processInfo.arguments.contains("-StaggeredFixture") {
                example = Ledger()
                for (bank,end,value) in [("First","2026-07-31",10000),("Second","2026-08-31",20000),("Third","2026-09-30",30000)] {
                    _ = try example.add(Statement(accountID: bank, accountLabel: bank, start: "2026-07-01",
                                                  end: end, openingCents: Int64(value), closingCents: Int64(value), transactions: []))
                }
            }
            if ProcessInfo.processInfo.arguments.contains("-CoverageFixture") {
                example = Ledger()
                for (start,end) in [("2026-06-29","2026-07-29"),("2026-08-28","2026-09-29")] {
                    _ = try example.add(Statement(accountID: "sample", accountLabel: "Sample bank",
                                                  start: start, end: end, openingCents: 100, closingCents: 99,
                                                  transactions: [Transaction(date: end, description: "Example", cents: -1, balanceCents: 99)]))
                }
            }
            #endif
            sample = example
        } catch {
            importResults.append(.init(file: "Sample statement", message: error.localizedDescription))
        }
    }

    func hideSample() { sample = nil }

    func reportPickerFailure(_ error: Error) {
        if !isImporting { importResults.removeAll { !$0.needsAttention } }
        importResults.append(.init(file: "Files", message: ImportError.fileAccess.localizedDescription))
        presentingResults = true
    }

    func importFiles(_ urls: [URL], folders: Bool = false) async {
        guard !urls.isEmpty else { return }
        if isImporting { scheduled.append((urls, folders)); return }
        guard storageError == nil else { return }
        // Folder access is granted to the parent. Hold the grant until
        // every descendant has been copied out of the provider.
        let scoped = folders ? urls.filter { $0.startAccessingSecurityScopedResource() } : []
        defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
        begin("Finding PDFs…")
        let jobs = await Task.detached(priority: .userInitiated) {
            ImportEngine.discover(urls, folders: folders)
        }.value
        let existing = importResults.filter { $0.needsAttention && ($0.job?.queued != nil || $0.status == .preview) }
        importResults = existing
        if jobs.isEmpty {
            importResults.append(.init(file: "Files", message: "No PDFs found. Choose a PDF or folder containing statements."))
        }
        await process(jobs)
        end()
    }

    #if targetEnvironment(simulator)
    private static func fixtureDirectory(_ flag: String) -> URL? {
        guard ProcessInfo.processInfo.arguments.contains(flag) else { return nil }
        let id = UUID(uuidString: ProcessInfo.processInfo.environment["ManualFixtureID"] ?? "") ?? UUID()
        return FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }
    static let manualFixture = fixtureDirectory("-ManualFixture")
    private static let cleanupFixture = fixtureDirectory("-CleanupFixture")
    private var denyRemoval = true
    #endif

    private func inboxForImport() throws -> StatementInbox {
        #if targetEnvironment(simulator)
        if let folder = Self.manualFixture {
            return try StatementInbox(root: folder.appendingPathComponent("Inbox"))
        }
        if let folder = Self.cleanupFixture {
            let inbox = try StatementInbox(root: folder.appendingPathComponent("Inbox"))
            let pdf = folder.appendingPathComponent("Synthetic.pdf")
            if !FileManager.default.fileExists(atPath: pdf.path) {
                let orange = ProcessInfo.processInfo.arguments.contains("-OrangeEverydayFixture")
                let flags = ProcessInfo.processInfo.arguments
                let data: Data
                if flags.contains("-ShiftedFixture") { data = ExampleStatement.shifted() }
                else if flags.contains("-ScanFixture") { data = try ExampleStatement.scannedHarbourStatement() }
                else if flags.contains("-AmbiguousFixture") { data = ExampleStatement.shifted(change: "5.00") }
                else { data = orange ? ExampleStatement.orangeEveryday() : ExampleStatement.pdf() }
                try data.write(to: pdf)
                _ = try inbox.enqueue(pdf)
                _ = try inbox.enqueue(pdf, name: "Synthetic copy.pdf")
            }
            return inbox
        }
        #endif
        return try StatementInbox.shared()
    }

    func drainInbox() async {
        if isImporting { waitingForInbox = true; return }
        guard storageError == nil else { return }
        do {
            let inbox = try inboxForImport()
            let known = Set(importResults.compactMap { $0.job?.queued?.id })
            for row in importResults where row.cleanupPending { retryCleanup(row) }
            for directory in try ProcessedPDF.leftovers(in: inbox.root) where !known.contains(directory.lastPathComponent) {
                let job = ImportEngine.Job(item: .init(directory: directory, name: "Processed PDF"))
                do { try ProcessedPDF.remove(directory) }
                catch {
                    importResults.append(.init(file: job.name, message: "Previously processed.", status: .duplicate, job: job))
                    presentingResults = true
                }
            }
            let items = try inbox.pending().filter { !known.contains($0.id) }
            guard !items.isEmpty else { return }
            begin("Checking shared PDFs…")
            importResults.removeAll { !$0.needsAttention }
            await process(items.map { ImportEngine.Job(item: $0) })
            end()
        } catch {
            // A locked device can temporarily make the group inaccessible.
            // Preserve the current batch until protected data is available.
            if !importResults.contains(where: { $0.file == "Shared inbox" && $0.job == nil }) {
                importResults.append(.init(file: "Shared inbox", message: StatementInbox.Failure.unavailable.localizedDescription))
            }
        }
    }

    func retry(_ outcome: ImportOutcome, password: String? = nil, remember: Bool = false,
               tryOthers: Bool = false) async {
        guard !isImporting, let job = outcome.job else { return }
        if outcome.cleanupPending {
            #if targetEnvironment(simulator)
            denyRemoval = false
            #endif
            retryCleanup(outcome)
            return
        }
        var jobs = [job]
        if tryOthers, password != nil {
            jobs += importResults.filter { $0.status == .locked && $0.id != job.id }.compactMap(\.job)
        }
        begin("Retrying import…")
        await process(jobs, password: password, remember: remember)
        end()
    }

    func discard(_ result: ImportOutcome) {
        guard !isImporting else { return }
        if result.cleanupPending { retryCleanup(result); return }
        do {
            try result.job?.queued?.remove()
            scanReviews[result.id] = nil
            previews[result.id] = nil
            importResults.removeAll { $0.id == result.id }
        } catch {
            replace(.init(file: result.file, message: "Could not remove the pending PDF. Unlock the phone and retry.",
                          job: result.job), previous: result.id)
        }
    }

    private var previews: [String: (ImportedStatement, String)] = [:]

    func importBrokerage(_ url: URL) async {
        guard !isImporting, storageError == nil, dashboardStorageError == nil, sample == nil else { return }
        begin("Checking brokerage statement…")
        defer { end() }
        let job = ImportEngine.Job(url: url)
        importResults.removeAll { !$0.needsAttention }
        do {
            let (statement, digest) = try await Task.detached(priority: .userInitiated) {
                let data = try Self.readFile(at: url, limit: StatementImporter.maxBytes)
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                if url.pathExtension.lowercased() == "csv" { return (try BrokerageCSV.read(data), digest) }
                let reading = try StatementImporter.inspect(data, passwords: [], savedPasswords: { try StatementPasswords.candidates() })
                guard case .brokerage(let statement) = reading.statement, reading.scannedPages.isEmpty else {
                    throw ImportError.missing("a searchable IBKR or Betashares brokerage PDF")
                }
                return (statement, digest)
            }.value
            try preview(statement, digest: digest, job: job, previous: job.id)
        } catch {
            let message = (error as? ImportError)?.localizedDescription ?? "Download the statement locally and choose it again."
            let hint = url.pathExtension.lowercased() == "csv" ? " Check the CSV example in Data Input." : " For locked PDFs use Import PDFs to enter the password."
            importResults.append(.init(file: job.name, message: message + hint))
        }
    }

    private func checkSources(_ statement: BrokerageStatement) throws {
        guard dashboardStorageError == nil,
              let overlay = try? JSONSerialization.jsonObject(with: Data((dashboard.brokerageOverlay ?? "{}").utf8)) as? [String: Any]
        else { throw ImportError.missing("saved portfolio data to check overlap") }
        let broker = ManualLot.brokerKey(statement.accountLabel.components(separatedBy: " ••")[0])
        guard let rows = (overlay["lots"] ?? []) as? [Any],
              let data = try? JSONSerialization.data(withJSONObject: rows),
              let lots = try? JSONDecoder().decode([ManualLot].self, from: data) else {
            throw ImportError.missing("saved manual lots to check overlap")
        }
        guard !lots.contains(where: { ManualLot.brokerKey($0.broker) == broker }) else {
            throw ImportError.missing("a distinct broker. Check existing manual lots in Add holding before importing this broker")
        }
    }

    private func preview(_ statement: BrokerageStatement, digest: String, job: ImportEngine.Job, previous: String) throws {
        if ledger.hasImported(digest) || ledger.brokerageStatements.contains(statement) {
            finishProcessed(job, previous: previous, message: "Identical statement already imported.", status: .duplicate)
            return
        }
        try statement.validateImport(against: ledger)
        try checkSources(statement)
        let document = ImportedStatement.brokerage(statement)
        previews[job.id] = (document, digest)
        let warning = dashboard.brokerageOverlay == nil ? "" : "\nCheck saved holdings for overlap. A newer or same-day legacy estimate can replace statement balances in Wealth until archived."
        replace(.init(file: job.name, message: document.summary + warning, status: .preview, job: job), previous: previous)
    }

    func approveBrokerage(_ result: ImportOutcome) {
        guard !isImporting, let job = result.job, let (document, digest) = previews.removeValue(forKey: result.id) else { return }
        do { try commit(document, digest: digest, job: job, previous: result.id) }
        catch {
            if job.queued != nil { report(error, job: job, previous: result.id) }
            else { replace(.init(file: job.name, message: error.localizedDescription), previous: result.id) }
        }
    }

    func approveScan(_ result: ImportOutcome, digest: String, checked: Set<Int>, account: String) -> Bool {
        guard !isImporting, let job = result.job, let (pdf, review) = scanSource(result),
              review.digest == digest, review.document.readyForScanApproval,
              review.accountCheck?.matches(account) != false,
              checked == Set(1...pdf.pageCount) else { return false }
        let document = review.document
        do {
            try commit(document, digest: digest, job: job, previous: result.id)
            scanReviews[result.id] = nil
        } catch { report(error, job: job, previous: result.id) }
        return true
    }

    private func begin(_ title: String) {
        isImporting = true
        batchLabel = title
        progress = 0
        presentingResults = true
    }

    private func end() {
        isImporting = false
        if !scheduled.isEmpty {
            let next = scheduled.removeFirst()
            Task { await importFiles(next.0, folders: next.1) }
        } else if waitingForInbox {
            waitingForInbox = false
            Task { await drainInbox() }
        }
    }

    private func replace(_ row: ImportOutcome, previous: String) {
        if let index = importResults.firstIndex(where: { $0.id == previous }) { importResults[index] = row }
        else { importResults.append(row) }
    }

    private func process(_ jobs: [ImportEngine.Job], password: String? = nil,
                         remember: Bool = false) async {
        for (index, original) in jobs.enumerated() {
            batchLabel = "Checking \(index + 1) of \(jobs.count) · \(original.name)"
            var job = original
            do {
                let current = ledger
                job = try await Task.detached(priority: .userInitiated) { try ImportEngine.stage(original) }.value
                guard let item = job.queued else { throw ImportError.fileAccess }
                let result = try await Task.detached(priority: .userInitiated) {
                    try autoreleasepool { try ImportEngine.read(item, ledger: current, supplied: password) }
                }.value
                switch result {
                case .duplicate:
                    finishProcessed(job, previous: original.id, message: "Identical PDF already imported.", status: .duplicate)
                case .ready(let reading, let digest):
                    let document = reading.statement
                    var warning = ""
                    if remember, let password, reading.passwordUsed != nil {
                        do { try StatementPasswords.remember(password, for: document.passwordAccount) }
                        catch { warning = "\nPassword could not be saved. Use Saved passwords to update it." }
                    }
                    if !reading.scannedPages.isEmpty {
                        scanReviews[job.id] = ScanReview(document: document, digest: digest, pages: reading.scannedPages, accountCheck: reading.accountCheck, password: reading.passwordUsed == nil ? nil : password)
                        let message = "On-device text recognition on \(reading.scannedPages.count) page(s). Compare these values with the original before adding.\n" + document.summary + warning
                        replace(.init(file: job.name, message: message, status: .scan, job: job), previous: original.id)
                    } else if case .brokerage(let statement) = document {
                        try preview(statement, digest: digest, job: job, previous: original.id)
                    } else {
                        try commit(document, digest: digest, job: job, previous: original.id, warning: warning)
                    }
                }
            } catch {
                // Only the selected PDF should report an incorrect password.
                if index > 0, case ImportError.wrongPassword = error {
                    replace(.init(file: job.name, message: ImportError.locked.localizedDescription,
                                  status: .locked, job: job), previous: original.id)
                } else { report(error, job: job, previous: original.id) }
            }
            progress = Double(index + 1) / Double(jobs.count)
        }
    }

    private func commit(_ document: ImportedStatement, digest: String, job: ImportEngine.Job,
                        previous: String, warning: String = "") throws {
        var updated = ledger
        if case .brokerage(let statement) = document { try checkSources(statement) }
        let count = try updated.importVerified(document, fingerprint: digest)
        do { try saveLedger(updated) } catch { throw ImportError.saveFailed }
        if count > 0 { sample = nil }
        let detail = count == 0 ? "All statement periods already imported." : document.summary
        finishProcessed(job, previous: previous, message: detail + warning, status: count > 0 ? .imported : .duplicate)
    }

    private func retryCleanup(_ row: ImportOutcome) {
        guard row.cleanupPending, let job = row.job else { return }
        finishProcessed(job, previous: row.id, message: row.message, status: row.status)
    }

    private func finishProcessed(_ job: ImportEngine.Job, previous: String, message: String, status: Status) {
        do {
            #if targetEnvironment(simulator)
            if Self.cleanupFixture != nil, denyRemoval, status == .imported {
                throw CocoaError(.fileWriteNoPermission)
            }
            #endif
            if let item = job.queued { try ProcessedPDF.remove(item.directory) }
            replace(.init(file: job.name, message: message, status: status), previous: previous)
        } catch {
            replace(.init(file: job.name, message: message, status: status, job: job), previous: previous)
            presentingResults = true
        }
    }

    private func report(_ error: Error, job: ImportEngine.Job, previous: String) {
        let status: Status
        let message: String
        switch error {
        case ImportError.locked, ImportError.wrongPassword:
            status = .locked
            message = error.localizedDescription
        case is ImportError, is StatementInbox.Failure, is StatementPasswords.Problem:
            status = .review
            message = error.localizedDescription
        default:
            status = .review
            message = ImportError.fileAccess.localizedDescription
        }
        replace(.init(file: job.name, message: message, status: status, job: job), previous: previous)
    }

    func saveUSDRates(_ rates: [String: Decimal]) throws {
        var updated = ledger
        updated.setUSDRates(rates)
        try saveLedger(updated)
    }

    private func saveLedger(_ updated: Ledger) throws {
        if storageError != nil { throw CocoaError(.fileWriteUnknown) }
        if let combinedURL {
            try LedgerArchive(ledger: updated, dashboard: dashboard).save(to: combinedURL)
        } else {
            let data = try JSONEncoder().encode(updated)
            try data.write(to: Self.protectedFile("Ledger.json"), options: [.atomic, .completeFileProtection])
        }
        ledger = updated
        ledgerRevision += 1
    }

    func readMerchantLibrary(_ file: URL) async throws -> MerchantLibrary {
        try await Task.detached(priority: .userInitiated) {
            try MerchantLibrary.read(Self.readFile(at: file, limit: MerchantLibrary.maxBytes))
        }.value
    }

    func replaceMerchantLibrary(_ library: MerchantLibrary?) throws {
        var updated = dashboard
        updated.merchantLibrary = library
        try saveDashboard(updated)
        ledgerRevision += 1
    }

    func importDesktopDashboard(_ url: URL) async throws {
        let snapshot = try await Task.detached(priority: .userInitiated) {
            try DashboardPayload.readDesktopExport(Self.readFile(at: url, limit: DashboardPayload.maxBytes))
        }.value
        var updated = dashboard
        updated.desktop = snapshot
        try saveDashboard(updated)
    }

    func copyConfirmedCategories(_ categories: [String: String]) throws {
        var updated = dashboard
        updated.deviceEdits.accept(categories)
        try saveDashboard(updated)
        ledgerRevision += 1
    }

    func saveCategoryReview(_ edits: DashboardEdits, desktop: Bool) throws {
        var updated = dashboard
        if desktop { updated.desktopEdits = edits }
        else { updated.deviceEdits = edits }
        try saveDashboard(updated)
    }

    func saveDashboardCategory(_ category: String, for ids: [String], in payload: DashboardPayload,
                               desktop: Bool, merchant: Bool, future: Bool) throws -> DashboardEdits.Change {
        var updated = dashboard
        var edits = desktop ? updated.desktopEdits : updated.deviceEdits
        guard let id = ids.first else { throw DashboardError.missingTransaction }
        let result = if ids.count > 1 {
            try edits.reviewExpenses(category, ids: ids, in: payload)
        } else {
            try edits.save(category, for: id, in: payload, allFromMerchant: merchant, forFuture: future)
        }
        if desktop { updated.desktopEdits = edits }
        else { updated.deviceEdits = edits }
        try saveDashboard(updated)
        return result
    }

    func updateBrokerageOverlay(_ value: String?) throws -> String {
        if let value {
            guard value.utf8.count <= 2_000_000 else { throw DashboardError.invalidExport }
            var updated = dashboard
            updated.brokerageOverlay = value
            try saveDashboard(updated)
        }
        return dashboard.brokerageOverlay ?? "{}"
    }

    private func saveDashboard(_ updated: DashboardArchive) throws {
        if let dashboardStorageError { throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: dashboardStorageError]) }
        if let combinedURL {
            try LedgerArchive(ledger: ledger, dashboard: updated).save(to: combinedURL)
        } else {
            let url = try Self.protectedFile("Dashboard.json")
            try JSONEncoder().encode(updated).write(to: url, options: [.atomic, .completeFileProtection])
        }
        dashboard = updated
    }

    private static func protectedFile(_ name: String) throws -> URL {
        #if targetEnvironment(simulator)
        if let folder = manualFixture ?? cleanupFixture {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder.appendingPathComponent(name)
        }
        #endif
        var folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true).appending(path: "MonthlyLedger")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        return folder.appending(path: name)
    }

    nonisolated private static func readFile(at url: URL, limit: Int) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        var coordinateError: NSError?
        var output: Result<Data, Error> = .failure(ImportError.unreadable)
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinateError) { file in
            output = Result {
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                return try handle.read(upToCount: limit + 1) ?? Data()
            }
        }
        if let coordinateError { throw coordinateError }
        return try output.get()
    }
}

extension LedgerStore {
    private func recoveryKey(create: Bool) throws -> SymmetricKey {
        let url = try Self.protectedFile("BankRecovery.key")
        if create && !FileManager.default.fileExists(atPath: url.path) {
            let key = SymmetricKey(size: .bits256)
            try key.withUnsafeBytes { try Data($0).write(to: url, options: [.withoutOverwriting, .completeFileProtection]) }
        }
        let bytes = try Data(contentsOf: url)
        guard bytes.count == 32 else { throw ImportError.unreadable }
        return SymmetricKey(data: bytes)
    }

    func bankBackup() throws -> Data {
        guard !isImporting, storageError == nil, sample == nil, !ledger.statements.isEmpty else { throw ImportError.unreadable }
        try ledger.validatedRecovery()
        let bytes = try JSONEncoder().encode(ledger)
        guard let sealed = try AES.GCM.seal(bytes, using: recoveryKey(create: true)).combined,
              sealed.count <= 64 * 1024 * 1024 else { throw ImportError.tooLarge }
        return sealed
    }

    func removePeriod(_ statement: Statement) throws {
        var updated = ledger
        try updated.removeBankPeriod(statement)
        let backup = try bankBackup()
        let url = try Self.protectedFile("BeforeRemoval.bank")
        try backup.write(to: url, options: [.atomic, .completeFileProtection])
        guard try Data(contentsOf: url) == backup else { throw ImportError.saveFailed }
        try saveLedger(updated)
    }

    func previewRecovery(_ file: URL?) throws -> Ledger {
        let limit = 64 * 1024 * 1024
        let data = try Self.readFile(at: file ?? Self.protectedFile("BeforeRemoval.bank"), limit: limit)
        guard data.count <= limit else { throw ImportError.tooLarge }
        let bytes = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: recoveryKey(create: false))
        let backup = try JSONDecoder().decode(Ledger.self, from: bytes)
        var preview = ledger
        _ = try preview.recoverBanks(from: backup)
        return backup
    }

    func restoreMissing(_ backup: Ledger, revision: Int) throws {
        guard !isImporting, sample == nil, revision == ledgerRevision else { throw ImportError.overlap }
        var updated = ledger
        _ = try updated.recoverBanks(from: backup)
        try saveLedger(updated)
    }
}

extension LedgerStore {
    var recoveryAvailable: Bool {
        !isImporting && storageError == nil && dashboardStorageError == nil && sample == nil
    }

    nonisolated static func readPortable(_ url: URL, passphrase: String) throws -> PortableBackup {
        try PortableBackup.open(readFile(at: url, limit: PortableBackup.limit), passphrase: passphrase)
    }

    func restorePortable(_ backup: PortableBackup) throws {
        guard recoveryAvailable else { throw RecoveryFailure.conflict }
        var next = archive
        let url = try Self.protectedFile("Recovered.json")
        try next.restore(backup) { try $0.save(to: url) }
        combinedURL = url
        ledger = next.ledger
        dashboard = next.dashboard
        ledgerRevision += 1
    }
}
