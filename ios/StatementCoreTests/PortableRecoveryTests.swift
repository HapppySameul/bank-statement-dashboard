import XCTest
@testable import StatementCore

final class PortableRecoveryTests: XCTestCase {
    private let phrase = "rain in the valley 🌿"

    func testCleanRecoveryAndRelaunch() throws {
        let source = try LedgerArchive.syntheticRecovery()
        let file = try PortableBackup.export(source, passphrase: phrase)
        XCTAssertNil(file.range(of: Data("River Bank".utf8)))
        XCTAssertNil(file.range(of: Data(phrase.utf8)))
        XCTAssertNotEqual(file, try PortableBackup.export(source, passphrase: phrase))
        let preview = try PortableBackup.open(file, passphrase: phrase)
        var clean = LedgerArchive()
        XCTAssertTrue(clean.isEmpty)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try clean.restore(preview) { try $0.save(to: url) }
        var restored = try LedgerArchive.load(from: url)
        XCTAssertThrowsError(try restored.restore(preview) { _ in XCTFail() })
        let ledger = restored.ledger
        XCTAssertEqual(ledger.statements, source.ledger.statements)
        XCTAssertEqual(ledger.brokerageStatements, source.ledger.brokerageStatements)
        XCTAssertEqual(ledger.cashSnapshots, source.ledger.cashSnapshots)
        XCTAssertEqual(ledger.statements.first?.transactions.map(\.cents), [-3000, 500, -1000])
        let month = ledger.review(month: "2026-03")
        XCTAssertEqual(month.creditCents, 500)
        XCTAssertEqual(month.debitCents, 4000)
        XCTAssertEqual(month.incompleteAccounts, [])
        XCTAssertEqual(try restored.ledger.importVerified(.bank(ledger.statements), fingerprint: String(repeating: "a", count: 64)), 0)
        XCTAssertEqual(try restored.ledger.importVerified(.brokerage(ledger.brokerageStatements[0]), fingerprint: String(repeating: "c", count: 64)), 0)
        XCTAssertTrue(ledger.hasImported(String(repeating: "b", count: 64)))
        let payload = try DashboardPayload.local(ledger, library: restored.dashboard.merchantLibrary)
        let edits = restored.dashboard.deviceEdits
        XCTAssertEqual(edits, source.dashboard.deviceEdits)
        let rows = try payload.transactionRows().map(edits.applying)
        XCTAssertEqual(rows[0]["category_source"] as? String, "imported_alias")
        XCTAssertEqual(rows[1]["kind"] as? String, "refund")
        XCTAssertEqual(rows[1]["category"] as? String, "Groceries")
        XCTAssertEqual(rows[1]["category_source"] as? String, "dashboard_manual")
        var later = rows[2]
        later["transaction_id"] = "new"
        later["edit_id"] = "new"
        later["review_status"] = "review"
        XCTAssertEqual(edits.applying(to: later)["category_source"] as? String, "merchant_rule")
        let report = StatementValuations.report(ledger)
        let months = try XCTUnwrap(report["months"] as? [[String: Any]])
        let total = try XCTUnwrap(months.last?["netWorth"] as? Double)
        let lot = try XCTUnwrap(PortableBackup(snapshot: restored).lots.first)
        XCTAssertEqual(total, 1055)
        XCTAssertEqual(Decimal(total) + lot.units * (lot.price ?? 0) * (lot.audRate ?? 0), 1235)
        XCTAssertEqual(lot.fxDate, "2026-03-31")
        XCTAssertEqual(lot.asOf, lot.fxDate)
    }

    func testRefuseDamagedFilesAndConflicts() throws {
        let source = try LedgerArchive.syntheticRecovery()
        let file = try PortableBackup.export(source, passphrase: phrase)
        XCTAssertThrowsError(try PortableBackup.export(source, passphrase: "short"))
        XCTAssertThrowsError(try PortableBackup.open(file, passphrase: "wrong password"))
        var unsupported = file
        unsupported[PortableBackup.magic.count] = 99
        var damaged = file
        damaged[damaged.count - 1] ^= 1
        for bad in [Data(), file.prefix(8), file.dropLast(), unsupported, damaged] {
            XCTAssertThrowsError(try PortableBackup.open(bad, passphrase: phrase))
        }
        let preview = try PortableBackup.open(file, passphrase: phrase)
        for dashboard in [DashboardArchive(brokerageOverlay: source.dashboard.brokerageOverlay),
                          DashboardArchive(deviceEdits: source.dashboard.deviceEdits),
                          DashboardArchive(merchantLibrary: source.dashboard.merchantLibrary)] {
            var target = LedgerArchive(dashboard: dashboard)
            XCTAssertThrowsError(try target.restore(preview) { _ in XCTFail() })
            XCTAssertTrue(target.ledger.statements.isEmpty)
            XCTAssertEqual(target.dashboard.deviceEdits, dashboard.deviceEdits)
            XCTAssertEqual(target.dashboard.brokerageOverlay, dashboard.brokerageOverlay)
        }
        var empty = LedgerArchive()
        XCTAssertThrowsError(try empty.restore(preview) { _ in throw CocoaError(.fileWriteOutOfSpace) })
        XCTAssertTrue(empty.isEmpty)
    }

    func testSourceCompatibleClosesAndUnsupportedData() throws {
        let source = try LedgerArchive.syntheticRecovery()
        let beta = try XCTUnwrap(source.ledger.brokerageStatements.first)
        func snapshot(_ checks: [String]) throws -> PortableBackup {
            let net = BrokerageStatement(accountID: beta.accountID, accountLabel: beta.accountLabel, start: beta.start,
                                         end: beta.end, currency: beta.currency, openingCents: 8999, closingCents: 8999,
                                         cashCents: beta.cashCents, holdings: beta.holdings, checks: checks)
            var archive = LedgerArchive()
            _ = try archive.ledger.add(.brokerage(net))
            return try PortableBackup(snapshot: archive)
        }
        XCTAssertNoThrow(try snapshot(["Account value movement", "Closing holdings plus cash", "Transaction totals and transfers"]))
        XCTAssertThrowsError(try snapshot(beta.checks))
        XCTAssertThrowsError(try snapshot(["unrecognized"]))
        var invalid = source
        invalid.dashboard.brokerageOverlay = #"{"lots":[{}]}"#
        XCTAssertThrowsError(try PortableBackup(snapshot: invalid))
        invalid.dashboard.brokerageOverlay = source.dashboard.brokerageOverlay?.replacingOccurrences(of: "North", with: "Betashares")
        XCTAssertThrowsError(try PortableBackup(snapshot: invalid))
    }

    func testMalformedBalancesAndQuotes() throws {
        var archive = LedgerArchive()
        let day = "2026-03-31"
        let row = Transaction(date: day, description: "Synthetic", cents: -1, balanceCents: 123)
        _ = try archive.ledger.add(Statement(accountID: "a", accountLabel: "Bank", start: day, end: day,
                                             openingCents: 100, closingCents: 99, transactions: [row]))
        XCTAssertThrowsError(try PortableBackup(snapshot: archive))
        var lot = try XCTUnwrap(PortableBackup(snapshot: .syntheticRecovery()).lots.first)
        func check(_ lot: ManualLot) throws -> PortableBackup {
            let overlay = try JSONEncoder().encode(["lots": [lot]])
            let dashboard = DashboardArchive(brokerageOverlay: String(decoding: overlay, as: UTF8.self))
            return try PortableBackup(snapshot: LedgerArchive(dashboard: dashboard))
        }
        lot.fxDate = nil
        XCTAssertThrowsError(try check(lot))
        lot.audRate = nil
        XCTAssertNoThrow(try check(lot))
        lot.price = nil
        XCTAssertThrowsError(try check(lot))
        lot.asOf = nil
        lot.source = nil
        XCTAssertNoThrow(try check(lot))
    }

    func testFailedDiskCommitKeepsExistingFilesAndMemory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let preview = try PortableBackup(snapshot: .syntheticRecovery())
        var target = LedgerArchive()
        let bank = root.appendingPathComponent("Ledger.json")
        let dashboard = root.appendingPathComponent("Dashboard.json")
        try JSONEncoder().encode(target.ledger).write(to: bank)
        try JSONEncoder().encode(target.dashboard).write(to: dashboard)
        let before = try [Data(contentsOf: bank), Data(contentsOf: dashboard)]
        let unavailable = root.appendingPathComponent("missing/Recovered.json")
        XCTAssertThrowsError(try target.restore(preview) { try $0.save(to: unavailable) })
        XCTAssertTrue(target.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: unavailable.path))
        XCTAssertEqual(try [Data(contentsOf: bank), Data(contentsOf: dashboard)], before)
    }

    func testOnlyPortableFieldsAndOriginalPDFReceiptsSurvive() throws {
        var source = LedgerArchive()
        let pdf = ExampleStatement.orangeEveryday()
        let document = try StatementImporter.readDocument(pdf)
        let receipt = String(repeating: "d", count: 64)
        _ = try source.ledger.importVerified(document, fingerprint: receipt)
        source.dashboard.desktop = try DashboardPayload.local(source.ledger)
        source.dashboard.desktopEdits.accept(["desktopOnly": "Groceries"])
        source.dashboard.brokerageOverlay = #"{"archived":{"doc":{"note":"legacyOnly"}}}"#
        let file = try PortableBackup.export(source, passphrase: phrase)
        let preview = try PortableBackup.open(file, passphrase: phrase)
        let decoded = String(decoding: try JSONEncoder().encode(preview), as: UTF8.self)
        XCTAssertFalse(decoded.contains("desktopOnly"))
        XCTAssertFalse(decoded.contains("legacyOnly"))
        var recovered = LedgerArchive()
        try recovered.restore(preview) { _ in }
        XCTAssertNil(recovered.dashboard.desktop)
        XCTAssertNil(recovered.dashboard.brokerageOverlay)
        XCTAssertEqual(recovered.dashboard.desktopEdits, DashboardEdits())
        XCTAssertEqual(try recovered.ledger.importVerified(document, fingerprint: receipt), 0)
        XCTAssertEqual(recovered.ledger.statements[0].transactions.compactMap(\.sourcePage), [1, 1, 2])
        try recovered.ledger.removeBankPeriod(recovered.ledger.statements[0])
        XCTAssertFalse(recovered.ledger.hasImported(receipt))
        XCTAssertFalse(recovered.isEmpty)
    }
}
