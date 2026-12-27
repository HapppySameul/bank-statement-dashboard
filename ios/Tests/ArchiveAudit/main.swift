// Private archive harness. Run only via check_archive.py, which captures
// the comparisons in memory and reports aggregate counts only.
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let passfile = root.deletingLastPathComponent().appendingPathComponent("statement_password.txt")
let pass = try? String(contentsOf: passfile, encoding: .utf8).trimmingCharacters(in: .newlines)
let files = try FileManager.default.subpathsOfDirectory(atPath: root.path)
    .filter { $0.lowercased().hasSuffix(".pdf") }.sorted()
var bank: [Statement] = []
var brokers: [BrokerageStatement] = []
var reports: [[String: Any]] = []
var ledger = Ledger()
var failures = 0

func read(_ path: String) throws {
    let data = try Data(contentsOf: root.appendingPathComponent(path))
    let statement = try StatementImporter.readDocument(data, password: pass)
    var itemQuantities: [String] = []
    let encoded: Data
    switch statement {
    case .bank(let rows):
        encoded = try JSONEncoder().encode(rows)
        bank += rows
    case .brokerage(let row):
        encoded = try JSONEncoder().encode(row)
        itemQuantities = row.holdings.map { NSDecimalNumber(decimal: $0.quantity).stringValue }
        brokers.append(row)
    }
    var item: [String: Any] = ["quantities": itemQuantities, "parsed": try JSONSerialization.jsonObject(with: encoded)]
    do { item["added"] = try ledger.add(statement) }
    catch { item["conflict"] = true }
    reports.append(item)
}
for file in files {
    autoreleasepool {
        do { try read(file) }
        catch { failures += 1; reports.append(["failed": true]) }
    }
}
var replay = Ledger()
var replayConflicts = 0
for broker in brokers.sorted(by: { $0.end > $1.end }) {
    _ = try replay.add(.brokerage(broker))
}
for statement in bank.sorted(by: { $0.end < $1.end }) {
    do { _ = try replay.add(statement) } catch { replayConflicts += 1 }
}
let restored = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
let payload: [String: Any] = ["files": reports, "failures": failures, "conflicts": replayConflicts,
    "dashboard": StatementValuations.report(restored), "reverse": StatementValuations.report(replay)]
FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: payload))
