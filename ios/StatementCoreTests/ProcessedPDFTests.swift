import XCTest
@testable import StatementCore

final class ProcessedPDFTests: XCTestCase {
    private final class Failure: FileManager, @unchecked Sendable {
        var blockRename = true
        override func moveItem(at srcURL: URL, to dstURL: URL) throws {
            if blockRename { throw CocoaError(.fileWriteNoPermission) }
            try super.moveItem(at: srcURL, to: dstURL)
        }
        override func removeItem(at URL: URL) throws { throw CocoaError(.fileWriteNoPermission) }
    }

    func testProtectedCopySurvivesFailureAndCleanupRetriesWithoutReimport() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let data = Data("%PDF-synthetic".utf8)
        let original = root.appendingPathComponent("original.pdf")
        try data.write(to: original)
        try data.write(to: directory.appendingPathComponent("source.pdf"))
        let denied = Failure()
        XCTAssertThrowsError(try ProcessedPDF.remove(directory, manager: denied))
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("source.pdf")), data)
        denied.blockRename = false
        XCTAssertThrowsError(try ProcessedPDF.remove(directory, manager: denied))
        XCTAssertFalse(manager.fileExists(atPath: directory.path))
        let leftovers = try ProcessedPDF.leftovers(in: root)
        XCTAssertEqual(leftovers.map(\.lastPathComponent), [directory.lastPathComponent])
        try ProcessedPDF.remove(XCTUnwrap(leftovers.first))
        try ProcessedPDF.remove(directory)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.path), ["original.pdf"])
        XCTAssertEqual(try Data(contentsOf: original), data)
    }
}
