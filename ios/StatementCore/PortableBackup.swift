import Foundation
import CryptoKit
import CommonCrypto

struct DashboardArchive: Codable, Sendable {
    var brokerageOverlay: String?
    var desktop: DashboardPayload?
    var desktopEdits = DashboardEdits()
    var deviceEdits = DashboardEdits()
    var merchantLibrary: MerchantLibrary?
}

// Restored installations have a single commit point, including on subsequent edits.
// Existing installations retain their separate files until an empty-store restore.
struct LedgerArchive: Codable, Sendable {
    var ledger = Ledger()
    var dashboard = DashboardArchive()

    var isEmpty: Bool {
        ledger.isPristine && dashboard.desktop == nil && dashboard.brokerageOverlay == nil &&
        dashboard.merchantLibrary == nil && dashboard.deviceEdits == DashboardEdits() &&
        dashboard.desktopEdits == DashboardEdits()
    }

    static func load(from url: URL) throws -> Self {
        try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func save(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtection])
    }

    mutating func restore(_ backup: PortableBackup, write: (Self) throws -> Void) throws {
        guard isEmpty else { throw RecoveryFailure.conflict }
        var dashboard = DashboardArchive(deviceEdits: backup.edits, merchantLibrary: backup.library)
        if !backup.lots.isEmpty {
            let data = try JSONEncoder().encode(["lots": backup.lots])
            guard data.count <= 2_000_000 else { throw RecoveryFailure.invalid }
            dashboard.brokerageOverlay = String(decoding: data, as: UTF8.self)
        }
        let next = Self(ledger: backup.ledger, dashboard: dashboard)
        try write(next)
        self = next
    }
}

enum RecoveryFailure: LocalizedError {
    case invalid, version, locked, conflict, phrase, empty, tooLarge

    var errorDescription: String? {
        switch self {
        case .invalid: "This data could not be verified. Check the original statements and holdings."
        case .version: "Unsupported backup. For an older bank export, use Same-install recovery."
        case .locked: "Wrong passphrase or damaged backup. Check both and try again."
        case .conflict: "This installation already has data. Restore requires an empty installation. Nothing will be merged or replaced."
        case .phrase: "Use at least 12 characters and no more than 1,024 UTF-8 bytes."
        case .empty: "No on-device records to back up."
        case .tooLarge: "The maximum backup size is 64 MB."
        }
    }
}

// v1: magic | version | 16-byte salt | CryptoKit combined AES-GCM (nonce, ciphertext, tag).
// Authenticate the whole header. The version fixes all parameters before any KDF work.
struct PortableBackup: Codable, Sendable {
    static let magic = Data("MonthlyLedger".utf8)
    static let limit = 64 * 1024 * 1024
    private static let version: UInt8 = 1
    private static let saltSize = 16
    let ledger: Ledger
    let edits: DashboardEdits
    let library: MerchantLibrary?
    let lots: [ManualLot]

    init(snapshot: LedgerArchive) throws {
        ledger = snapshot.ledger
        var labels = snapshot.dashboard.deviceEdits
        labels.reviewTicket = nil
        labels.cardRound = nil
        edits = labels
        library = snapshot.dashboard.merchantLibrary
        struct Overlay: Decodable { let lots: [ManualLot]? }
        let data = Data((snapshot.dashboard.brokerageOverlay ?? "{}").utf8)
        guard data.count <= 2_000_000 else { throw RecoveryFailure.invalid }
        lots = try JSONDecoder().decode(Overlay.self, from: data).lots ?? []
        try validate()
    }

    private func validate() throws {
        guard !ledger.statements.isEmpty || !ledger.brokerageStatements.isEmpty || !lots.isEmpty ||
                edits != DashboardEdits() || library != nil else { throw RecoveryFailure.empty }
        try ledger.validatePortable()
        guard edits.validForRecovery, library?.validForRecovery != false,
              Set(lots.map(\.id)).count == lots.count,
              try JSONEncoder().encode(["lots": lots]).count <= 2_000_000 else { throw RecoveryFailure.invalid }
        let brokers = Set(ledger.brokerageStatements.map { ManualLot.brokerKey($0.accountLabel) })
        var seen = Set<LotKey>()
        for lot in lots {
            let broker = ManualLot.brokerKey(lot.broker)
            guard !broker.isEmpty, !brokers.contains(broker), !lot.symbol.isEmpty, !lot.exchange.isEmpty,
                  DisplayRates.codes.contains(lot.currency), lot.units > 0, lot.units < 10_000_000_000, lot.cost > 0,
                  (lot.price == nil) == (lot.asOf == nil),
                  lot.currency == "AUD" ? (lot.audRate == 1 && lot.fxDate == nil) : ((lot.audRate == nil) == (lot.fxDate == nil)),
                  lot.cost < 1_000_000_000_000, StatementDate.validDay(lot.date),
                  lot.price.map({ $0 > 0 && $0 * lot.units < 1_000_000_000_000 &&
                      (lot.asOf ?? "") >= lot.date && StatementDate.validDay(lot.asOf ?? "") }) ?? true,
                  lot.audRate.map({ $0 > 0 && $0 < 100_000 }) ?? true,
                  lot.fxDate.map(StatementDate.validDay) ?? true,
                  (lot.price ?? 0) * lot.units * (lot.audRate ?? 1) < 90_000_000_000_000,
                  seen.insert(LotKey(broker: broker, symbol: lot.symbol, exchange: lot.exchange,
                                     currency: lot.currency, date: lot.date, units: lot.units)).inserted
            else { throw RecoveryFailure.invalid }
        }
    }

    private struct LotKey: Hashable {
        let broker, symbol, exchange, currency, date: String
        let units: Decimal
    }

    private static func key(_ phrase: String, salt: Data) throws -> SymmetricKey {
        let bytes = Array(phrase.precomposedStringWithCanonicalMapping.utf8)
        guard !bytes.isEmpty, bytes.count <= 1024 else { throw RecoveryFailure.phrase }
        var key = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeBytes { password in
            salt.withUnsafeBytes { rawSalt in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password.bindMemory(to: CChar.self).baseAddress,
                                      password.count, rawSalt.bindMemory(to: UInt8.self).baseAddress, rawSalt.count,
                                      CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &key, 32)
            }
        }
        guard status == kCCSuccess else { throw RecoveryFailure.invalid }
        return SymmetricKey(data: key)
    }

    static func export(_ source: LedgerArchive, passphrase: String) throws -> Data {
        guard passphrase.trimmingCharacters(in: .whitespacesAndNewlines).count >= 12 else { throw RecoveryFailure.phrase }
        let payload = try JSONEncoder().encode(Self(snapshot: source))
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let header = magic + [version] + salt
        guard payload.count + header.count + 28 <= limit else { throw RecoveryFailure.tooLarge }
        let sealed = try AES.GCM.seal(payload, using: key(passphrase, salt: salt), authenticating: header)
        guard let combined = sealed.combined else { throw RecoveryFailure.invalid }
        return header + combined
    }

    static func open(_ file: Data, passphrase: String) throws -> Self {
        guard file.count <= limit else { throw RecoveryFailure.tooLarge }
        guard file.starts(with: magic + [version]) else { throw RecoveryFailure.version }
        let header = file.prefix(magic.count + 1 + saltSize)
        guard file.count > header.count + 28 else { throw RecoveryFailure.locked }
        let key = try key(passphrase, salt: header.suffix(saltSize))
        let bytes: Data
        do {
            let box = try AES.GCM.SealedBox(combined: file.dropFirst(header.count))
            bytes = try AES.GCM.open(box, using: key, authenticating: header)
        } catch { throw RecoveryFailure.locked }
        let backup = try JSONDecoder().decode(Self.self, from: bytes)
        try backup.validate()
        return backup
    }
}
