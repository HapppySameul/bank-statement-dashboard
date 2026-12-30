import Foundation

struct Listing: Hashable, Identifiable {
    let symbol, name, exchange, currency: String
    var id: String { "\(symbol) · \(exchange) · \(currency)" }
    static let catalog = [
        Listing(symbol:"QLTY", name:"Betashares Global Quality Leaders ETF", exchange:"ASX", currency:"AUD"),
        Listing(symbol:"VOO", name:"Vanguard S&P 500 ETF", exchange:"NYSE ARCA", currency:"USD"),
        Listing(symbol:"A200", name:"Betashares Australia 200 ETF", exchange:"ASX", currency:"AUD"),
        Listing(symbol:"NDQ", name:"Betashares Nasdaq 100 ETF", exchange:"ASX", currency:"AUD"),
        Listing(symbol:"IVV", name:"iShares Core S&P 500", exchange:"ASX", currency:"AUD"),
        Listing(symbol:"IVV", name:"iShares Core S&P 500", exchange:"NYSE ARCA", currency:"USD"),
        Listing(symbol:"AAPL", name:"Apple", exchange:"NASDAQ", currency:"USD"),
        Listing(symbol:"MSFT", name:"Microsoft", exchange:"NASDAQ", currency:"USD"),
        Listing(symbol:"QQQ", name:"Invesco QQQ", exchange:"NASDAQ", currency:"USD")
    ]
    var hasFeed: Bool {
        exchange == "ASX" && currency == "AUD" && name.hasPrefix("Betashares ") &&
        symbol.range(of: #"^[A-Z0-9]{2,6}$"#, options: .regularExpression) != nil
    }
    static func venue(_ input: String) -> String {
        let key = input.uppercased().split(whereSeparator: \.isWhitespace).joined(separator:" ")
        return ["XASX":"ASX", "ARCX":"NYSE ARCA", "ARCA":"NYSE ARCA", "NYSEARCA":"NYSE ARCA",
                "XNAS":"NASDAQ", "XETR":"XETRA"][key] ?? key
    }

    static func search(_ term: String) -> [Listing] {
        let key = term.trimmingCharacters(in: .whitespacesAndNewlines)
        return catalog.filter { key.isEmpty || ($0.id + " " + $0.name).localizedCaseInsensitiveContains(key) }
    }

    // Issuer-published daily NAV, never an intraday trade or a purchase price.
    func nav(_ csv: String, through today: String) -> (String, Decimal)? {
        var last: (String, Decimal)?
        let lines = csv.split(whereSeparator: \.isNewline)
        guard hasFeed, lines.first == "Fund,Date,NAV,Distribution,Total Fund Return" else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        for line in lines.dropFirst() {
            let f = line.split(separator:",", omittingEmptySubsequences:false).map(String.init)
            guard f.count == 5, f[0] == symbol, f[1] > (last?.0 ?? ""), f[1] <= today,
                  let day = formatter.date(from:f[1]), formatter.string(from:day) == f[1],
                  let price = ManualLot.number(f[2]) else { return nil }
            last = (f[1], price)
        }
        return last
    }
}

struct ManualLot: Codable, Identifiable {
    var id = UUID()
    let broker, symbol, exchange, currency, date: String
    let units, cost: Decimal
    var price: Decimal?
    var asOf, source: String?
    var audRate: Decimal?
    var fxDate: String?

    static func number(_ value: String) -> Decimal? {
        guard value.range(of:#"^[0-9]{1,10}(\.[0-9]{1,8})?$"#,options:.regularExpression) != nil,
              let n = Decimal(string:value,locale:Locale(identifier:"en_US_POSIX")), n > 0 else { return nil }
        return n
    }

    static func brokerKey(_ name: String) -> String {
        let key = name.precomposedStringWithCompatibilityMapping.lowercased().filter { $0.isLetter || $0.isNumber }
        if key.contains("ibkr") || key.contains("interactivebrokers") { return "ibkr" }
        if key.contains("betashares") { return "betashares" }
        return key
    }

    func overlaps(_ other: Self) -> Bool {
        Self.brokerKey(broker) == Self.brokerKey(other.broker) && symbol == other.symbol &&
        exchange == other.exchange && currency == other.currency && date == other.date && units == other.units
    }

    mutating func convert(_ rates: DisplayRates?) {
        if currency == "AUD" { audRate = 1 }
        else if let rates, let (quote,aud) = rates.ratio(currency) {
            audRate = Decimal(aud) / Decimal(quote)
            fxDate = rates.date
        }
    }
}
