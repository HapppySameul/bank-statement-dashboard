import SwiftUI

struct StatementRatesScreen: View {
    let dates: [String]
    let onSave: ([String: Decimal]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var entries: [String: String]
    @State private var error: String?

    init(dates: [String], rates: [String: Decimal], onSave: @escaping ([String: Decimal]) throws -> Void) {
        self.dates = dates
        self.onSave = onSave
        _entries = State(initialValue: rates.mapValues { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...8))) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(dates, id: \.self) { day in
                        LabeledContent(label(day)) {
                            TextField("AUD per USD", text: Binding(get: { entries[day, default: ""] },
                                                                   set: { entries[day] = $0 }))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .accessibilityLabel("AUD per USD for \(label(day))")
                        }
                    }
                } header: {
                    Text("AUD for 1 USD")
                } footer: {
                    Text("Use the rate for each statement’s closing date. A blank field keeps that statement in USD. Rates are saved on this device.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("USD exchange rates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
    }

    private func label(_ day: String) -> String {
        let iso = StatementDate.formatter("yyyy-MM-dd")
        return iso.date(from: day).map(StatementDate.formatter("d MMM yyyy").string(from:)) ?? day
    }

    private func save() {
        var rates: [String: Decimal] = [:]
        for (day, input) in entries {
            let value = input.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
            if value.isEmpty { continue }
            guard value.range(of: #"^\d{1,8}(?:\.\d{1,8})?$"#, options: .regularExpression) != nil,
                  let rate = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")), rate > 0 else {
                error = "Enter a positive exchange rate for \(label(day))."
                return
            }
            rates[day] = rate
        }
        do {
            try onSave(rates)
            dismiss()
        } catch {
            self.error = "The exchange rates could not be saved. Try again."
        }
    }
}
