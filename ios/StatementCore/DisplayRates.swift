import Foundation

/// Frankfurter v1 publishes quote units per EUR. Never mix days or providers.
struct DisplayRates: Codable, Equatable {
    static let codes = ["AUD","USD","INR","CNY","HKD","JPY","EUR","GBP","CHF","CAD","SGD","NZD","KRW","SEK","NOK","MXN"]
    let amount: Decimal
    let base: String
    let date: String
    let rates: [String: Decimal]

    static func read(_ data: Data?, now: Date = Date()) -> Self? {
        guard let data, let table = try? JSONDecoder().decode(Self.self, from: data),
              table.base == "EUR", table.amount == 1,
              let age = table.age(now), age >= 0,
              codes.allSatisfy({ table.ratio($0) != nil }) else { return nil }
        return table
    }

    func age(_ now: Date) -> Int? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd"
        guard let day = format.date(from: date), format.string(from: day) == date else { return nil }
        return Int(floor(now.timeIntervalSince(day) / 86400))
    }

    func units(_ code: String) -> Decimal? {
        if code == "EUR" { return 1 }
        guard Self.codes.contains(code), let value = rates[code], value > 0, value < 100000 else { return nil }
        return value
    }

    // Send an exact integer ratio to the web view for decimal display arithmetic.
    func ratio(_ code: String) -> (Int64, Int64)? {
        func scaled(_ value: Decimal?) -> Int64? {
            guard let value else { return nil }
            let scaled = value * 100_000_000
            let integer = NSDecimalNumber(decimal: scaled).int64Value
            return integer > 0 && Decimal(integer) == scaled ? integer : nil
        }
        guard let quote = scaled(units(code)), let aud = scaled(units("AUD")) else { return nil }
        return (quote, aud)
    }
}

struct DisplayMoney {
    let code: String
    let table: DisplayRates?

    func text(_ amount: Decimal) -> String {
        let original = amount.formatted(.currency(code: "AUD").presentation(.isoCode))
        guard code != "AUD", let (quote, aud) = table?.ratio(code) else { return original }
        var value = amount * Decimal(quote) / Decimal(aud)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, ["JPY","KRW"].contains(code) ? 0 : 2, .plain)
        return rounded.formatted(.currency(code: code).presentation(.isoCode)) + " · " + original
    }
}
