import Foundation

/// Only call after the ledger has durably recorded this PDF's fingerprint.
/// Rename first so a crash or partial recursive deletion cannot turn the
/// remaining files into an unreadable import job on the next launch.
enum ProcessedPDF {
    static func leftovers(in root: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter {
            $0.pathExtension == "processed" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil
        }.map { $0.deletingPathExtension() }
    }

    static func remove(_ directory: URL, manager: FileManager = .default) throws {
        guard UUID(uuidString: directory.lastPathComponent) != nil else { throw CocoaError(.fileWriteInvalidFileName) }
        let processed = directory.appendingPathExtension("processed")
        func exists(_ url: URL) throws -> Bool {
            do { _ = try manager.attributesOfItem(atPath: url.path); return true }
            catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                return false
            }
        }
        if try exists(directory) {
            try manager.moveItem(at: directory, to: processed)
        }
        if try exists(processed) { try manager.removeItem(at: processed) }
    }
}
