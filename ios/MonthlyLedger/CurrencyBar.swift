import SwiftUI

struct CurrencyBar: View {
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
        HStack {
            Menu {
                Picker("Display currency", selection: $code) {
                    ForEach(DisplayRates.codes, id: \.self) { item in
                        Text(item + " · " + (Locale.current.localizedString(forCurrencyCode: item) ?? item)).tag(item)
                    }
                }
            } label: {
                Label(code, systemImage: "chevron.up.chevron.down").frame(minHeight: 44)
            }
            .accessibilityLabel("Display currency " + code)
            .accessibilityIdentifier("displayCurrency")
            TimelineView(.periodic(from: Date(), by: 3600)) { context in
                VStack(alignment: .leading) {
                    if failed { Text("Refresh failed").foregroundStyle(.orange) }
                    if code == "AUD" {
                        Text("Original AUD totals")
                    } else if let table, table.ratio(code) != nil {
                        if (table.age(context.date) ?? 5) > 4 { Text("Stale rate").foregroundStyle(.orange) }
                        Text("Frankfurter · " + table.date + " · all periods")
                    } else {
                        Text("Rate missing · showing AUD").foregroundStyle(.orange)
                    }
                }.font(.caption)
            }
            Spacer()
            Button { Task { await refresh() } } label: {
                Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Refresh public exchange rates")
            .disabled(fetching)
        }.padding(.leading)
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

extension CategoryReview.Item {
    var sourceAmount: Decimal {
        Decimal(string: String(amount), locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(amount)
    }
}
