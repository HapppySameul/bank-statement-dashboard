import CryptoKit
import Foundation

enum ImportEngine {
    struct Job: Identifiable {
        let id: String
        let name: String
        let source: URL?
        let queued: StatementInbox.Item?
        let problem: String?

        init(item: StatementInbox.Item) {
            id = item.id
            name = item.name
            queued = item
            source = nil
            problem = nil
        }

        init(url: URL, problem: String? = nil) {
            id = UUID().uuidString
            name = url.lastPathComponent
            source = url
            queued = nil
            self.problem = problem
        }
    }

    enum Result {
        case duplicate
        case ready(StatementImporter.Reading, String)
    }

    static func discover(_ urls: [URL], folders: Bool) -> [Job] {
        var jobs: [Job] = []
        for url in urls {
            let scope = url.startAccessingSecurityScopedResource()
            defer { if scope { url.stopAccessingSecurityScopedResource() } }
            if !folders {
                jobs.append(Job(url: url))
                continue
            }
            let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]
            var failures: [URL] = []
            let items = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys,
                                                        options: [.skipsHiddenFiles, .skipsPackageDescendants]) { item, _ in
                failures.append(item)
                return true
            }
            guard let items else {
                jobs.append(Job(url: url, problem: "Could not access the folder. Choose it again in Files."))
                continue
            }
            while let item = items.nextObject() as? URL {
                guard let values = try? item.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else {
                    items.skipDescendants()
                    continue
                }
                if item.pathExtension.lowercased() == "pdf", values.isRegularFile == true { jobs.append(Job(url: item)) }
            }
            jobs += failures.map { Job(url: $0, problem: "Folder access failed. Download this item locally and retry.") }
        }
        return jobs.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func stage(_ job: Job) throws -> Job {
        if job.queued != nil { return job }
        guard let source = job.source else { throw ImportError.fileAccess }
        let inbox = try StatementInbox.shared()
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        var failure: NSError?
        var result: Swift.Result<StatementInbox.Item, Error> = .failure(ImportError.fileAccess)
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &failure) { url in
            result = Swift.Result { try inbox.enqueue(url, name: job.name) }
        }
        guard failure == nil else { throw ImportError.fileAccess }
        return Job(item: try result.get())
    }

    static func read(_ item: StatementInbox.Item, ledger: Ledger, supplied: String?) throws -> Result {
        let data = try Data(contentsOf: item.url, options: .mappedIfSafe)
        guard data.count <= StatementImporter.maxBytes else { throw ImportError.tooLarge }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard !ledger.hasImported(digest) else { return .duplicate }
        let reading = try StatementImporter.inspect(data, passwords: supplied.map { [$0] } ?? [],
                                                     correctingPassword: supplied != nil,
                                                     savedPasswords: { try StatementPasswords.candidates() })
        return .ready(reading, digest)
    }
}

extension ImportedStatement {
    var passwordAccount: StatementPasswords.Entry {
        switch self {
        case .bank(let statements):
            let ids = Set(statements.map(\.accountID))
            if ids.count == 1, let first = statements.first { return .init(id: first.accountID, label: first.accountLabel) }
            let group = ids.sorted().joined(separator: "/")
            return .init(id: group, label: "HSBC · \(ids.count) accounts")
        case .brokerage(let snapshot):
            return .init(id: snapshot.accountID, label: snapshot.accountLabel)
        }
    }

    var summary: String {
        switch self {
        case .bank(let rows):
            return rows.map { row in
                "\(row.accountLabel) · \(row.start) – \(row.end)\n\(row.transactions.count) transactions · Closing \(amount(row.closingCents, "AUD")) · Reconciled"
            }.joined(separator: "\n")
        case .brokerage(let snapshot):
            let held = snapshot.holdings.map { holding in
                let price = holding.unitPrice?.formatted(.number.precision(.fractionLength(0...10))) ?? "unavailable"
                let listing = holding.exchange ?? "venue unspecified"
                let kind = holding.price == nil ? "implied price" : "price"
                return "\(holding.symbol) · \(listing) × \(holding.quantity) · \(kind) \(price) · \(amount(holding.marketValueCents, snapshot.currency))"
            }.joined(separator: "\n")
            return "\(snapshot.accountLabel) · \(snapshot.start) – \(snapshot.end)\nClosing \(amount(snapshot.closingCents, snapshot.currency)) · Cash \(amount(snapshot.cashCents, snapshot.currency))\n"
                + snapshot.checks.joined(separator: " · ") + "\n" + held
        }
    }

    private func amount(_ cents: Int64, _ currency: String) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: currency).presentation(.isoCode))
    }
}
