#if targetEnvironment(simulator) || SWIFT_PACKAGE
import Foundation

extension LedgerArchive {
    static func syntheticRecovery() throws -> Self {
        let day = "2026-03-31"
        var archive = Self()
        let bank = Statement(accountID: "river", accountLabel: "River Bank", start: "2026-03-01", end: day,
                             openingCents: 100_000, closingCents: 96_500, transactions: [
            Transaction(date: "2026-03-01", description: "SQ *Blue Lantern STORE", cents: -3_000, balanceCents: 97_000),
            Transaction(date: "2026-03-06", description: "Refund Rose Cafe", cents: 500, balanceCents: 97_500),
            Transaction(date: day, description: "KFC", cents: -1_000, balanceCents: 96_500)
        ])
        _ = try archive.ledger.importVerified(.bank([bank]), fingerprint: String(repeating: "a", count: 64))
        let csv = BrokerageCSV.header + "\nBetashares,12345678,2026-03-31,AUD,ASX,A200,2,40,80,10,90"
        let broker = try BrokerageCSV.read(Data(csv.utf8))
        _ = try archive.ledger.importVerified(.brokerage(broker), fingerprint: String(repeating: "b", count: 64))
        let config = #"{"version":2,"aliases":[{"match":"Blue Lantern","category":"General Retail","requires":["Store"]}]}"#
        let rules = try MerchantLibrary.read(Data(config.utf8))
        archive.dashboard.merchantLibrary = rules
        let payload = try DashboardPayload.local(archive.ledger, library: rules)
        _ = try archive.dashboard.deviceEdits.save("Groceries", for: bank.id + "/1", in: payload,
                                                   allFromMerchant: false, forFuture: false)
        _ = try archive.dashboard.deviceEdits.save("Travel", for: bank.id + "/2", in: payload,
                                                   allFromMerchant: false, forFuture: true)
        let lot = ManualLot(broker: "North", symbol: "VOO", exchange: "NYSE ARCA", currency: "USD",
                            date: "2026-03-02", units: 3, cost: 75, price: 40, asOf: day,
                            source: "Synthetic quote", audRate: 1.5, fxDate: day)
        archive.dashboard.brokerageOverlay = String(decoding: try JSONEncoder().encode(["lots": [lot]]), as: UTF8.self)
        return archive
    }
}
#endif
