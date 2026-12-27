import SwiftUI

struct CurrencyPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var code: String
    @Binding var table: DisplayRates?
    @State private var fetching = false
    @State private var failed = false
    static let cacheKey = "displayRates.v1"

    static func cached() -> DisplayRates? {
        let cached = DisplayRates.read(UserDefaults.standard.data(forKey: cacheKey))
        let bundled = Bundle.main.url(forResource: "ReferenceRates", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
        return [cached, DisplayRates.read(bundled)].compactMap { $0 }.max { $0.date < $1.date }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { Task { await refresh() } } label: {
                        Label(fetching ? "Refreshing…" : "Refresh public exchange rates", systemImage: "arrow.clockwise")
                    }
                    .disabled(fetching)
                } footer: {
                    if failed { Text("Refresh failed. Saved rates are unchanged.") }
                    if let table {
                        Text("Frankfurter · " + table.date + " · one rate for all periods")
                        if (table.age(Date()) ?? 5) > 4 { Text("These exchange rates may be stale.") }
                    } else {
                        Text("Rates unavailable. Showing original AUD totals.")
                    }
                }
                Section("Display only · saved amounts stay in AUD") {
                    ForEach(DisplayRates.codes, id: \.self) { item in
                        Button {
                            code = item
                            dismiss()
                        } label: {
                            HStack {
                                Text(item).bold()
                                Text(Locale.current.localizedString(forCurrencyCode: item) ?? item)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if code == item { Image(systemName: "checkmark").accessibilityHidden(true) }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(code == item ? .isSelected : [])
                        .disabled(item != "AUD" && table?.ratio(item) == nil)
                    }
                }
            }
            .navigationTitle("Display currency")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    @MainActor private func refresh() async {
        fetching = true
        defer { fetching = false }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(from: URL(string: "https://api.frankfurter.dev/v1/latest")!)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let updated = DisplayRates.read(data), updated.date >= (table?.date ?? "") else {
                failed = true
                return
            }
            UserDefaults.standard.set(data, forKey: Self.cacheKey)
            table = updated
            failed = false
        } catch { failed = true }
    }
}

extension EnvironmentValues {
    @Entry var displayMoney = DisplayMoney(code: "AUD", table: nil)
}
