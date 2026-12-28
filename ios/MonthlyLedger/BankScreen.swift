import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class FeedSession: ObservableObject {
    @Published var accounts = [BankFeed.Account]()
    @Published var source = "Openfeed"
    @Published var message = ""
    @Published var working = false
    @Published var results = [String: String]()
    @Published var snapshot: UUID?
    private var attempt: Date {
        get { UserDefaults.standard.object(forKey: "lastFeedAttempt") as? Date ?? .distantPast }
        set { UserDefaults.standard.set(newValue, forKey: "lastFeedAttempt") }
    }

    func refreshIfDue(_ store: LedgerStore) async {
        guard UserDefaults.standard.bool(forKey: "refreshBanks"), !working,
              !store.isImporting, store.sample == nil, Date().timeIntervalSince(attempt) >= 21600,
              let connection = BankConnection.load() else { return }
        await sync(store, connection)
    }

    func run(_ operation: () async throws -> Void) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do { try await operation() }
        catch { message = (error as? BankConnection.Failure ?? .unavailable).rawValue }
    }

    func sync(_ store: LedgerStore, _ connection: BankConnection?) async {
        await run {
            attempt = Date()
            snapshot = nil
            accounts = []
            if let connection {
                try receive(await connection.sync(), source: "Openfeed", store: store)
                return
            }
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-FeedFixture") {
                try store.seedFeedTest()
                let json = #"{"accounts":[{"id":"demo","bank":"BOQ","name":"Example","lastFour":"1111","currency":"AUD","from":"2025-02-01","to":"2025-02-01","closingMinor":750,"transactions":[{"id":"a","date":"2025-02-01","description":"Coffee","amountMinor":-250,"status":"POSTED"}]}]}"#
                try receive(JSONDecoder().decode(BankFeed.self, from: Data(json.utf8)), source: "Example", store: store)
            }
            #endif
        }
    }

    func receive(_ feed: BankFeed, source: String, store: LedgerStore) throws {
        guard Set(feed.accounts.map(\.id)).count == feed.accounts.count else { throw BankConnection.Failure.unavailable }
        snapshot = UUID()
        self.source = source
        accounts = feed.accounts
        results = [:]
        message = accounts.isEmpty ? "No accounts shared." : ""
        guard source != "CSV" else { return }
        for account in accounts {
            if let link = store.ledger.feedLinks?[source + ":" + account.id] {
                apply(account, key: link.accountID, store: store)
            }
        }
    }

    func apply(_ account: BankFeed.Account, key: String, store: LedgerStore) {
        guard BankFeed(accounts: accounts).unique(account) else {
            results[account.id] = "Held for review · Missing or ambiguous identity"
            return
        }
        do {
            let count = try store.applyFeed(account, key: key, source: source)
            results[account.id] = "Added \(count) posted"
        } catch {
            results[account.id] = "Held for review · " + ((error as? ImportError)?.localizedDescription ?? "Unable to save")
        }
    }
}

struct BankScreen: View {
    @ObservedObject var store: LedgerStore
    @ObservedObject var session: FeedSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage("refreshBanks") private var refresh = false
    @State private var address = ""
    @State private var secret = ""
    @State private var connection = BankConnection.load()
    @State private var picking = false
    @State private var mapping = [String: String]()
    @State private var revoke = false
    private var fixture: Bool {
        #if targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("-FeedFixture")
        #else
        false
        #endif
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Read-only · Openfeed") {
                    if connection == nil && !fixture {
                        Text("Import a recent PDF per account first. Pair only with your own private connector.")
                        TextField("https://connector.example", text: $address)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Pairing key", text: $secret)
                    }
                    if !fixture {
                        Button("Connect Bank") {
                            Task { await session.run {
                                if connection == nil {
                                    connection = try BankConnection.pair(address, key: secret)
                                    secret = ""
                                }
                                guard let connection else { return }
                                openURL(try await connection.connect())
                                session.message = "After consenting, return here and tap Sync All."
                            } }
                        }
                    }
                    if connection != nil || fixture {
                        Button("Sync All") { Task { await session.sync(store, fixture ? nil : connection) } }
                        if !fixture {
                            Toggle("Refresh every 6 hours while active", isOn: $refresh)
                            Button("Disconnect", role: .destructive) { revoke = true }
                        }
                    }
                    Button("Import bank CSV") { picking = true }
                    if session.working { ProgressView() }
                    if !session.message.isEmpty { Text(session.message) }
                }
                ForEach(session.accounts) { account in
                    Section(account.bank + " · " + account.name) {
                        accountView(account)
                    }
                }
                if let links = store.ledger.feedLinks {
                    Section("Last successful sync") {
                        ForEach(links.keys.sorted(), id: \.self) { key in
                            if let link = links[key] {
                                let missing = session.snapshot != nil && key.hasPrefix(session.source + ":") && !session.accounts.contains { session.source + ":" + $0.id == key }
                                Text("\(key.prefix(while: { $0 != ":" })) · \(link.bank) · \(label(link.accountID))\n\(link.from) – \(link.to)\n\(link.synced.formatted())\(Date().timeIntervalSince(link.synced) > 86400 ? " · Stale" : "")\(missing ? " · Not in current list" : "")")
                            }
                        }
                    }
                }
                Section("Check against statements") {
                    Text("ING savings interest can be missing. HSBC inward NPP details can be incomplete. Posting dates and descriptions may differ. Keep PDFs for gaps. Coverage depends on bank and product.")
                }
            }
            .disabled(session.working)
            .onChange(of: session.snapshot) { mapping = [:] }
            .navigationTitle("Bank sync")
            .toolbar { Button("Done") { dismiss() } }
            .confirmationDialog("Revoke connector tokens? Also end data sharing in Openfeed. Imported history stays here.", isPresented: $revoke, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) {
                    refresh = false
                    Task { await session.run {
                        try await connection?.disconnect()
                        connection = nil
                        session.accounts = []
                        session.message = "Disconnected. Check sharing in Openfeed."
                    } }
                }
                Button("Forget pairing only · tokens remain on server", role: .destructive) {
                    refresh = false
                    do { try BankConnection.forget(); connection = nil; session.accounts = [] }
                    catch { session.message = "Could not forget pairing." }
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                          size <= 10_000_000 else { throw ImportError.tooLarge }
                    try session.receive(BankFeed.csv(String(contentsOf: url, encoding: .utf8)), source: "CSV", store: store)
                } catch { session.message = "Check the bank CSV format and 10 MB limit." }
            }
        }
    }

    private func label(_ key: String) -> String {
        store.ledger.statements.first { $0.accountID == key }?.accountLabel ?? "Unknown"
    }

    @ViewBuilder private func accountView(_ account: BankFeed.Account) -> some View {
        if let link = store.ledger.feedLinks?[session.source + ":" + account.id], link.from > account.from {
            Text("Earlier rows before " + link.from + " outside continuous statement coverage were skipped.")
        }
        Text("\(session.source) · \(account.currency) · \(account.identity ?? "Identity unavailable")\n\(account.from) – \(account.to)")
        if let result = session.results[account.id] { Text(result)
            if result.hasPrefix("Held") {
                Text("Compare posted dates and amounts to the PDF. Retry after the next bank update. For delayed postings, keep the original history and check the next statement before resuming.")
            }
        }
        DisclosureGroup("Preview posted rows") {
            ForEach(Array(account.transactions.enumerated()), id: \.offset) { _, row in
                if row.status == "POSTED" {
                    Text("\(row.date) · \(row.description) · \(String(describing: Decimal(row.amountMinor) / 100))")
                }
            }
        }
        let linkKey = session.source + ":" + account.id
        if store.ledger.feedLinks?[linkKey]?.wroteStatement == false {
            Button("Remove unused match") {
                do {
                    try store.releaseUnusedLink(linkKey)
                    mapping[account.id] = nil
                    session.results[account.id] = nil
                } catch { session.message = "Match retained. Review account history." }
            }
        }
        if account.currency != "AUD" {
            Text("Unsupported currency. Only AUD bank accounts can sync.")
        } else if account.closingMinor == nil {
            Text("Balance unavailable. Retry later.")
        } else if BankFeed(accounts: session.accounts).unique(account),
                  let key = store.ledger.verifiedKey(for: account) {
            let link = store.ledger.feedLinks?[session.source + ":" + account.id]
            if let link, link.accountID != key {
                Text("Held · Previous mapping conflicts with this PDF. Review imported history before changing accounts.")
            } else if link == nil {
                Button("Match to " + label(key)) { mapping[account.id] = key }
                if mapping[account.id] == key {
                    Button("Confirm import to " + label(key)) { session.apply(account, key: key, store: store) }
                    Button("Cancel match") { mapping[account.id] = nil }
                }
            } else if session.source == "CSV" {
                Button("Confirm CSV to " + label(key)) { session.apply(account, key: key, store: store) }
            }
        } else {
            Text("Held · Need one matching bank and masked account on both sides. Check sharing and import the correct PDF.")
        }
    }
}
