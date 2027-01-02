import SwiftUI
import UniformTypeIdentifiers

struct PortableRecovery: View {
    enum Mode: String, Identifiable {
        case create, restore
        var id: Self { self }
    }

    @ObservedObject var store: LedgerStore
    let mode: Mode
    let completed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var passphrase = ""
    @State private var confirmation = ""
    @State private var url: URL?
    @State private var picking = false
    @State private var exporting = false
    @State private var file: BankFile?
    @State private var preview: PortableBackup?
    @State private var working = false
    @State private var message = ""
    @State private var saved: String?
    @State private var filename = "MonthlyLedger-" + UUID().uuidString.prefix(8) + ".mlbackup"

    private var omissions: String {
        "Excludes original files, PDF passwords, desktop and legacy portfolio snapshots, review sessions, display settings and cached display rates. Currency conversions can differ."
    }

    var body: some View {
        NavigationStack {
            Form {
                if let saved {
                    Section("Backup saved") {
                        Text(saved).accessibilityIdentifier("Saved backup filename")
                        Text("Keep this file and your passphrase safe. You need both to restore your data.")
                    }
                } else if let preview {
                    summary(preview)
                } else {
                    if mode == .restore {
                        Section {
                            Button(url?.lastPathComponent ?? "Choose backup in Files") { picking = true }
                        }
                    }
                    if mode == .create || url != nil {
                        Section {
                            Text("Keep your passphrase separate from the file. A lost passphrase cannot be recovered.")
                            SecureField("Recovery passphrase", text: $passphrase)
                                .textContentType(mode == .create ? .newPassword : .password)
                            if mode == .create {
                                SecureField("Confirm passphrase", text: $confirmation)
                                    .textContentType(.newPassword)
                                Text("Use at least 12 characters. Choose several unrelated words.")
                                    .font(.footnote)
                            }
                        }
                        Section {
                            Button(mode == .create ? "Save to Files" : "Preview backup") { process() }
                                .disabled(passphrase.isEmpty || (mode == .create && confirmation.isEmpty))
                        } footer: {
                            if mode == .create {
                                Text("Includes bank and brokerage statements, manual holdings, saved categories and merchant rules. Save privately in Files, outside the app. \(omissions)")
                            }
                        }
                    }
                }
                if working { ProgressView("Checking backup…") }
                if !message.isEmpty { Text(message) }
            }
            .scrollDismissesKeyboard(.immediately)
            .disabled(working)
            .navigationTitle(preview != nil ? "Check backup" : mode == .create ? "Create backup" : "Restore backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(saved == nil ? "Cancel" : "Done") { dismiss() } } }
            .onAppear { if mode == .restore && url == nil { picking = true } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
                if case .success(let selection) = result {
                    url = selection
                    message = ""
                }
            }
            .fileExporter(isPresented: $exporting, document: file, contentType: .data, defaultFilename: filename) { result in
                file = nil
                switch result {
                case .success(let destination): saved = destination.lastPathComponent
                case .failure: message = "Could not save backup. Check the destination and try again."
                }
            }
        }
    }

    @ViewBuilder private func summary(_ backup: PortableBackup) -> some View {
        let ledger = backup.ledger
        let accounts = ledger.accountCount
        let rows = ledger.statements.reduce(0) { $0 + $1.transactions.count }
        let closes = ledger.brokerageStatements.count
        let positions = ledger.brokerageStatements.reduce(0) { $0 + $1.holdings.count }
        let library = backup.library
        let imported = (library?.aliasCount ?? 0) + (library?.overrideCount ?? 0) + (library?.salaryCount ?? 0)
        Section("In this backup") {
            DisclosureGroup("\(accounts) bank account\(accounts == 1 ? "" : "s") · \(rows) transaction\(rows == 1 ? "" : "s")") {
                ForEach(ledger.statements) { item in
                    DisclosureGroup {
                        ForEach(item.transactions.indices, id: \.self) { index in
                            let row = item.transactions[index]
                            Text("\(row.date) · \(row.description)\n\(row.cents > 0 ? "+" : "")\(amount(row.cents, "AUD"))")
                        }
                    } label: {
                        Text("\(item.accountLabel) · \(item.start) – \(item.end)\n\(item.transactions.count) transactions · Close \(amount(item.closingCents, "AUD"))")
                    }
                }
            }
            DisclosureGroup("\(closes) brokerage close\(closes == 1 ? "" : "s") · \(positions) position\(positions == 1 ? "" : "s")") {
                ForEach(ledger.brokerageStatements.indices, id: \.self) { index in
                    let item = ledger.brokerageStatements[index]
                    Text("\(item.accountLabel) · \(item.end) · \(amount(item.closingCents, item.currency))\n\(item.holdings.map(\.symbol).joined(separator: ", "))")
                }
            }
            DisclosureGroup("\(backup.lots.count) manual holding\(backup.lots.count == 1 ? "" : "s")") {
                ForEach(backup.lots) { lot in
                    VStack(alignment: .leading) {
                        Text("\(lot.broker) · \(lot.symbol) · \(lot.units.formatted()) units")
                        if let price = lot.price, let day = lot.asOf {
                            Text("\(lot.currency) \(price.formatted()) per unit · \(day)")
                        } else { Text("Quote unavailable") }
                        if lot.currency != "AUD" {
                            if let rate = lot.audRate, let date = lot.fxDate {
                                Text("AUD \(rate.formatted()) per \(lot.currency) · \(date)")
                            } else { Text("FX unavailable") }
                        }
                    }
                }
            }
            LabeledContent("Saved categories", value: "\(backup.edits.correctionCount)")
            LabeledContent("Future rules", value: "\(backup.edits.ruleCount)")
            LabeledContent("Imported merchant rules", value: "\(imported)")
        }
        Section {
            Text(omissions).font(.footnote)
            if store.archive.isEmpty {
                Text("Restore requires an empty installation. Existing records cannot be overwritten.")
            } else {
                Text(RecoveryFailure.conflict.localizedDescription)
            }
            Button("Confirm restore") {
                do {
                    try store.restorePortable(backup)
                    completed()
                } catch { message = "Could not restore. Check available storage and reopen the backup. Nothing changed." }
            }
            .disabled(!store.archive.isEmpty || !store.recoveryAvailable)
        }
    }

    private func amount(_ cents: Int64, _ code: String) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: code).presentation(.isoCode))
    }

    private func process() {
        if mode == .create && passphrase != confirmation {
            message = "Passphrases do not match."
            return
        }
        working = true
        message = ""
        let phrase = passphrase
        passphrase = ""
        confirmation = ""
        let snapshot = store.archive
        Task {
            defer { working = false }
            do {
                if mode == .create {
                    let data = try await Task.detached(priority: .userInitiated) {
                        try PortableBackup.export(snapshot, passphrase: phrase)
                    }.value
                    file = BankFile(data)
                    exporting = true
                } else if let url {
                    preview = try await Task.detached(priority: .userInitiated) {
                        try LedgerStore.readPortable(url, passphrase: phrase)
                    }.value
                }
            } catch {
                message = (error as? RecoveryFailure)?.localizedDescription ?? "Cannot read this backup. Check the file and saved data."
            }
        }
    }
}
