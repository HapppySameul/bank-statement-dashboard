import SwiftUI

struct ImportReportScreen: View {
    @ObservedObject var store: LedgerStore
    @Environment(\.dismiss) private var dismiss
    @State private var unlocking: LedgerStore.ImportOutcome?
    @State private var removing: LedgerStore.ImportOutcome?

    private var rows: [LedgerStore.ImportOutcome] { store.importResults }
    private var locked: [LedgerStore.ImportOutcome] { rows.filter { $0.status == .locked } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        count("Selected", rows.count)
                        count("Imported", rows.filter { $0.status == .imported }.count)
                        count("Skipped", rows.filter { $0.status == .duplicate }.count)
                        count("Review", rows.filter { $0.needsAttention }.count)
                    }
                    if store.isImporting {
                        ProgressView(value: store.progress) {
                            Text(store.batchLabel).font(.footnote).lineLimit(2)
                        }
                    } else if let first = locked.first {
                        Button("Unlock \(locked.count) PDF\(locked.count == 1 ? "" : "s")") { unlocking = first }
                            .buttonStyle(.borderedProminent)
                    } else if rows.isEmpty {
                        Text("Import PDFs from Files, choose a folder or share PDFs to Monthly Ledger.")
                    }
                } footer: {
                    if rows.contains(where: { $0.job?.queued != nil }) {
                        Text("PDFs awaiting review stay in the protected inbox on this device until imported or removed.")
                    }
                }
                Section {
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(row.file).font(.subheadline.weight(.semibold))
                                    .lineLimit(2).truncationMode(.middle)
                                Spacer()
                                Text(row.status.rawValue)
                                    .foregroundStyle(row.needsAttention ? Color.orange : Color.green)
                                    .font(.caption.weight(.semibold))
                            }
                            Text(row.message).font(.footnote).foregroundStyle(.secondary)
                            if row.cleanupPending {
                                Label("A processed PDF copy may remain in the protected inbox. Unlock your phone and retry removal. Your ledger is saved.",
                                      systemImage: "exclamationmark.triangle")
                                    .font(.footnote).foregroundStyle(.orange)
                                Button("Retry removal") { Task { await store.retry(row) } }
                                    .buttonStyle(.borderless).disabled(store.isImporting)
                            } else if row.needsAttention, row.job != nil {
                                HStack(spacing: 18) {
                                    switch row.status {
                                    case .locked:
                                        Button("Unlock") { unlocking = row }
                                    case .scan:
                                        Button("Confirm figures") { store.approveScan(row) }
                                    default:
                                        Button("Retry") { Task { await store.retry(row) } }
                                    }
                                    Button("Remove", role: .destructive) { removing = row }
                                }
                                .buttonStyle(.borderless)
                                .font(.subheadline.weight(.medium))
                                .disabled(store.isImporting)
                            }
                        }
                        .padding(.vertical, 5)
                    }
                }
            }
            .navigationTitle("Import results")
            .navigationBarTitleDisplayMode(.inline)
            .tint(Color(red: 0.08, green: 0.38, blue: 0.29))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(store.isImporting) }
            }
            .interactiveDismissDisabled(store.isImporting)
            .sheet(item: $unlocking) { row in
                PasswordEditor(title: "Unlock statement", label: row.file, otherFiles: max(0, locked.count - 1)) {
                    value, remember, batch in
                    Task { await store.retry(row, password: value, remember: remember, tryOthers: batch) }
                }
            }
            .confirmationDialog("Remove this pending copy from the inbox?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
            ) { row in Button("Remove copy", role: .destructive) { store.discard(row) } }
        }
    }

    private func count(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading) {
            Text(value.formatted()).font(.title2.bold().monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PasswordEditor: View {
    let title: String
    let label: String
    let otherFiles: Int?
    let submit: (String, Bool, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var remember = true
    @State private var batch = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(label).font(.subheadline.weight(.semibold))
                    SecureField("PDF password", text: $password)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .privacySensitive()
                }
                if let otherFiles {
                    Section {
                        Toggle("Remember for this account", isOn: $remember)
                        if otherFiles > 0 { Toggle("Try on \(otherFiles) other locked PDFs", isOn: $batch) }
                    } footer: {
                        Text("Monthly Ledger saves a working password in this iPhone’s Keychain and automatically tries saved passwords on locked PDFs.")
                    }
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { password = ""; dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(otherFiles == nil ? "Update" : "Unlock") {
                        let supplied = password
                        password = ""
                        dismiss()
                        submit(supplied, remember, batch)
                    }.disabled(password.isEmpty)
                }
            }
            .onDisappear { password = "" }
        }
        .presentationDetents([.medium, .large])
    }
}

struct SavedPasswordsScreen: View {
    @StateObject private var access = StatementPasswords.Management()
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var editing: StatementPasswords.Entry?
    @State private var deleting: StatementPasswords.Entry?

    var body: some View {
        NavigationStack {
            List {
                if let message = access.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                if access.authorised {
                    Section {
                        if access.entries.isEmpty { Text("No saved PDF passwords.") }
                        ForEach(access.entries) { entry in
                            HStack {
                                Text(entry.label)
                                Spacer()
                                Button("Update") { editing = entry }
                                Button("Delete", role: .destructive) { deleting = entry }
                            }.buttonStyle(.borderless)
                        }
                    } footer: {
                        Text("To add an account, unlock its PDF during import and choose Remember for this account.")
                    }
                } else {
                    Button("Unlock saved passwords") { Task { await access.authenticate() } }
                }
            }
            .navigationTitle("Saved passwords").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await access.authenticate() }
            .onChange(of: phase) { _, value in
                if value == .background || (value == .inactive && access.authorised) {
                    access.lock()
                    editing = nil
                    deleting = nil
                }
            }
            .onDisappear { access.lock() }
            .sheet(item: $editing) { entry in
                PasswordEditor(title: "Update password", label: entry.label, otherFiles: nil) { value, _, _ in
                    access.change(entry, to: value)
                }
            }
            .confirmationDialog("Remove this account’s saved PDF password?", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
            ) { entry in Button("Remove password", role: .destructive) { access.change(entry, to: nil) } }
        }
    }
}
