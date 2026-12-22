import XCTest
@testable import CliClaCore

final class SpecialScannerTests: XCTestCase {
    let fm = FileManager.default
    func testDeepProjectAndReproducibility() throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let project = root.appendingPathComponent("a/b/c/d/e/f/g/h")
        let artifact = project.appendingPathComponent("node_modules")
        try fm.createDirectory(at: artifact, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: project.appendingPathComponent("package.json"))
        try Data(repeating: 1, count: 16384).write(to: artifact.appendingPathComponent("file"))
        let scanner = ProjectArtifactsScanner()
        XCTAssertTrue(scanner.scan(roots: [root.path], minBytes: 1, maxDepth: 5).isEmpty)
        let record = try XCTUnwrap(scanner.scan(roots: [root.path], minBytes: 1).first)
        XCTAssertEqual(scanner.buildRemovalFinding(for: record).risk, .review)
        XCTAssertFalse(record.hasLockfile)
        try Data("{}".utf8).write(to: project.appendingPathComponent("package-lock.json"))
        let locked = try XCTUnwrap(scanner.scan(roots: [root.path], minBytes: 1).first)
        XCTAssertTrue(locked.hasLockfile)
        XCTAssertEqual(scanner.buildRemovalFinding(for: locked).risk, .review)
    }

    func testExtendedReadOnly() throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let cache = root.appendingPathComponent("Library/Caches")
        let desktop = root.appendingPathComponent("Desktop")
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        try fm.createDirectory(at: desktop, withIntermediateDirectories: true)
        let bytes = Data(repeating: 7, count: 1024 * 1024)
        try bytes.write(to: cache.appendingPathComponent("binary"))
        try bytes.write(to: desktop.appendingPathComponent("file"))
        let scanner = DuplicatesScanner()
        let groups = scanner.scanExtended(home: root.path)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.files.filter(\.isServiceCopy).count, 1)
        XCTAssertTrue(group.files.allSatisfy(\.isReadOnly))
        for file in group.files {
            XCTAssertFalse(scanner.canRemove([file], from: groups))
            XCTAssertEqual(scanner.buildRemovalFinding(for: file).risk, .personal)
        }

        // A second personal copy makes one of them removable. The app file stays locked and is not the retained copy.
        try bytes.write(to: desktop.appendingPathComponent("file 2"))
        let wider = scanner.scanExtended(home: root.path)
        let mixed = try XCTUnwrap(wider.first)
        XCTAssertEqual(mixed.files.filter(\.isReadOnly).map(\.isServiceCopy), [true])
        XCTAssertEqual(mixed.files.filter(\.isSuggestedKeep).count, 1)
        XCTAssertEqual(mixed.extraCopies.count, 1)
        XCTAssertTrue(scanner.canRemove(mixed.extraCopies, from: wider))
        let rest = DuplicateGroup(sha256Hex: mixed.sha256Hex, fileSizeBytes: mixed.fileSizeBytes,
                                  files: mixed.files.filter { !$0.isSuggestedKeep })
        XCTAssertTrue(rest.extraCopies.isEmpty, "The last personal copy is never offered")
        XCTAssertFalse(scanner.canRemove(mixed.files.filter { !$0.isReadOnly }, from: wider))
        XCTAssertFalse(scanner.canRemove(mixed.files.filter(\.isServiceCopy), from: wider))
    }

    func testCategories() {
        XCTAssertEqual(LargeFileCategory.classify(fileName: "rp.db"), .database)
        XCTAssertEqual(LargeFileCategory.classify(fileName: "cards.apkg"), .archive)
        XCTAssertEqual(LargeFileCategory.classify(fileName: "backup.bin"), .other)
        XCTAssertEqual(LargeFileCategory.classify(fileName: "Tool.mlmodelc/weights/weight.bin"), .vmOrModel)
        XCTAssertEqual(LargeFileCategory.classify(fileName: "agent", executable: true), .executable)
    }
}
