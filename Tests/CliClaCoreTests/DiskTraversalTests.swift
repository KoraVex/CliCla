import XCTest
import Darwin
@testable import CliClaCore

final class DiskTraversalTests: XCTestCase {
    private let scanner = DiskScanner()
    private let fm = FileManager.default
    private var root: URL!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try fm.removeItem(at: root) }
    }

    func testOverlappingRootsAndIndependentLinkSizes() throws {
        let parent = root.appendingPathComponent("group")
        let a = parent.appendingPathComponent("a")
        let b = parent.appendingPathComponent("b")
        for dir in [a, b] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        let file = a.appendingPathComponent("file")
        try Data(repeating: 1, count: 131072).write(to: file)
        try fm.linkItem(at: file, to: a.appendingPathComponent("another"))
        try fm.linkItem(at: file, to: b.appendingPathComponent("third"))
        let bytes = try XCTUnwrap(scanner.measurePath(file.path)).allocatedBytes
        let stats = scanner.scanRoots([parent.path, root.path, parent.path + "/"], options: .init(minTopLevelBytes: 0))
        XCTAssertEqual(stats.totalFiles, 3)
        XCTAssertEqual(stats.deduplicatedHardlinks, 2)
        XCTAssertEqual(Set(stats.nodes.map(\.path)), Set([parent.path, a.path, b.path]))
        for node in stats.nodes {
            XCTAssertEqual(node.allocatedBytes, bytes, node.path)
            XCTAssertEqual(node.allocatedBytes, scanner.measurePath(node.path)?.allocatedBytes)
            XCTAssertEqual(node.hasHardlinksDeduplicated, node.path != b.path)
        }
    }

    func testNestedRepositoryAndPrivateStateReachOnlyTheirAncestors() throws {
        let group = root.appendingPathComponent("group")
        for (i, marker) in [".git", ".git", "login.sqlite", "Backup", "id_ed25519", ".env.local", "cache"].enumerated() {
            let nested = group.appendingPathComponent("\(i)/deep")
            try fm.createDirectory(at: nested, withIntermediateDirectories: true)
            let url = nested.appendingPathComponent(marker)
            if i == 0 || marker == "Backup" {
                try fm.createDirectory(at: url, withIntermediateDirectories: true)
            } else {
                try Data([42]).write(to: url)
            }
        }
        let stats = scanner.scanRoots([root.path, group.path], options: .init(minTopLevelBytes: 0))
        XCTAssertEqual(stats.inaccessibleCount, 0)
        XCTAssertEqual(stats.nodes.count, 8)
        for node in stats.nodes {
            XCTAssertEqual(node.containsRepository, ["group", "0", "1"].contains(node.name), node.name)
            XCTAssertEqual(node.containsPrivateState, ["group", "2", "3", "4", "5"].contains(node.name), node.name)
        }
    }

    func testMissingAndSymlinkRootsAndCancellation() throws {
        let target = root.appendingPathComponent("actual/nested")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try Data([1]).write(to: target.appendingPathComponent("file"))
        let alias = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: target.deletingLastPathComponent())
        XCTAssertNil(scanner.measurePath(alias.path))
        XCTAssertNil(scanner.measurePath(alias.appendingPathComponent("nested/file").path))
        let inaccessible = scanner.scanRoots([alias.appendingPathComponent("nested").path, root.appendingPathComponent("missing").path])
        XCTAssertEqual(inaccessible.inaccessibleCount, 2)
        XCTAssertTrue(inaccessible.nodes.isEmpty)
        let stats = scanner.scanRoots([root.path], options: .init(minTopLevelBytes: 0))
        XCTAssertEqual(stats.nodes.map(\.name), ["actual"])
        XCTAssertEqual(stats.totalFiles, 1)
        let token = ScanCancellationToken()
        token.cancel()
        XCTAssertTrue(scanner.scanRoots([root.path], cancellationToken: token).nodes.isEmpty)
    }

    func testUnreadableDescendantIsNotAnEmptyDirectory() throws {
        try XCTSkipIf(geteuid() == 0)
        let locked = root.appendingPathComponent("group/locked")
        try fm.createDirectory(at: locked, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(locked.path, 0), 0)
        defer { _ = chmod(locked.path, 0o700) }
        let stats = scanner.scanRoots([root.path, locked.deletingLastPathComponent().path])
        XCTAssertEqual(stats.inaccessibleCount, 1)
        XCTAssertEqual(stats.nodes.count, 2)
        for node in stats.nodes { XCTAssertEqual(node.inaccessibleCount, 1) }
    }

    func testNestedRootReportsDirectFilesAndRespectsExclusions() throws {
        let group = root.appendingPathComponent("group")
        let nested = group.appendingPathComponent("nested")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let file = group.appendingPathComponent("file")
        let secret = nested.appendingPathComponent("secret.key")
        try Data([1]).write(to: file)
        try Data([2]).write(to: secret)
        let stats = scanner.scanRoots([root.path, group.path],
                                      options: .init(minTopLevelBytes: 0, excludedPrefixes: [secret.path]))
        XCTAssertEqual(stats.totalFiles, 1)
        XCTAssertEqual(stats.totalDirectories, 2)
        XCTAssertEqual(Set(stats.nodes.map(\.name)), Set(["group", "nested", "file"]))
        XCTAssertFalse(stats.nodes.contains(where: \.containsPrivateState))
        let parent = try XCTUnwrap(stats.nodes.first { $0.name == "group" })
        XCTAssertEqual(parent.allocatedBytes, scanner.measurePath(file.path)?.allocatedBytes)
    }
}

extension DiskTraversalTests {
    func testDeviceFSBoundary() {
        let path = NSHomeDirectory() + "/Library/Developer/CoreDevice/DeviceFS"
        XCTAssertTrue(DiskScanner.Options().excludedPrefixes.contains(path))
        let guardrail = SafetyGuard()
        for item in [path, path + "/device/DiagnosticReports", (path as NSString).deletingLastPathComponent] {
            XCTAssertFalse(guardrail.isPathSafeToMutate(item).safe)
        }
    }
}
