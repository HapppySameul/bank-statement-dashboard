import Foundation

struct StatementInbox: Sendable {
    static let group = "group.com.bankstatementdashboard.monthlyledger"
    static let byteLimit = 20 * 1024 * 1024
    let root: URL

    enum Failure: LocalizedError {
        case unavailable, oversized, invalid
        var errorDescription: String? {
            switch self {
            case .unavailable: "The shared inbox is unavailable. Use Import PDFs in Monthly Ledger."
            case .oversized: "This PDF exceeds the 20 MB limit."
            case .invalid: "Choose a PDF that is downloaded and available in Files."
            }
        }
    }

    struct Item: Identifiable, Sendable {
        let directory: URL
        let name: String
        var id: String { directory.lastPathComponent }
        var url: URL { directory.appendingPathComponent("source.pdf") }
        func remove() throws { try FileManager.default.removeItem(at: directory) }
    }

    static func shared() throws -> StatementInbox {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw Failure.unavailable
        }
        return try StatementInbox(root: container.appendingPathComponent("PDFInbox", isDirectory: true))
    }

    init(root: URL) throws {
        var folder = root
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        self.root = folder
    }

    // Publish the whole directory in one rename. Files supplied by the host
    // are only valid inside the NSItemProvider completion handler.
    func enqueue(_ source: URL, name: String? = nil) throws -> Item {
        let manager = FileManager.default
        let key = UUID().uuidString
        let staging = root.appendingPathComponent("." + key, isDirectory: true)
        let ready = root.appendingPathComponent(key, isDirectory: true)
        let filename = name.flatMap { $0.isEmpty ? nil : $0 } ?? source.lastPathComponent
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard try input.seekToEnd() <= Self.byteLimit else { throw Failure.oversized }
        try input.seek(toOffset: 0)
        guard let data = try input.read(upToCount: Self.byteLimit + 1), data.count <= Self.byteLimit,
              data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil else { throw Failure.invalid }
        try manager.createDirectory(at: staging, withIntermediateDirectories: false,
                                    attributes: [.protectionKey: FileProtectionType.complete])
        do {
            try data.write(to: staging.appendingPathComponent("source.pdf"), options: .completeFileProtection)
            try Data(filename.utf8).write(to: staging.appendingPathComponent("name"), options: .completeFileProtection)
            try manager.moveItem(at: staging, to: ready)
        } catch {
            try? manager.removeItem(at: staging)
            throw error
        }
        return Item(directory: ready, name: filename)
    }

    func pending() throws -> [Item] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey],
                                                     options: .skipsHiddenFiles)
            .filter { UUID(uuidString: $0.lastPathComponent) != nil }
            .map { directory in
                let name = try String(contentsOf: directory.appendingPathComponent("name"), encoding: .utf8)
                return Item(directory: directory, name: name)
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
