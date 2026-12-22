import XCTest
@testable import CliClaCore

final class ExecutionBoundaryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    private var ignore: IgnoreListStore { IgnoreListStore(filePath: root.appendingPathComponent("ignored").path) }
    private var executor: ActionExecutor {
        ActionExecutor(auditLogger: AuditLogger(logFilePath: root.appendingPathComponent("audit").path), ignoreStore: ignore)
    }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func finding(_ url: URL, action: ActionKind = .directUnlink) -> Finding {
        Finding(path: url.path, displayName: "test", category: "test", estimatedBytes: 1, risk: .safe,
            source: .systemCollector, explanation: "", consequence: "", action: action)
    }

    func testMissingAndReplacedTargets() async throws {
        let file = root.appendingPathComponent("cache")
        XCTAssertFalse(SafetyGuard().isPathSafeToMutate(file.path).safe)
        let missing = finding(file)
        try Data([1]).write(to: file)
        let stale = finding(file)
        try FileManager.default.moveItem(at: file, to: root.appendingPathComponent("old"))
        try Data([2]).write(to: file)
        let results = await executor.execute(findings: [missing, stale], dryRun: false)
        XCTAssertEqual(results.map(\.succeeded), [false, false])
        XCTAssertEqual(try Data(contentsOf: file), Data([2]))
    }

    func testNestedRepositoryAndSymlinkAncestor() async throws {
        let tree = root.appendingPathComponent("tree")
        try FileManager.default.createDirectory(at: tree.appendingPathComponent("inner/.git"), withIntermediateDirectories: true)
        let file = tree.appendingPathComponent("inner/keep")
        try Data([1]).write(to: file)
        let link = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tree)
        let results = await executor.execute(findings: [finding(tree), finding(link.appendingPathComponent("inner/keep"))], dryRun: false)
        XCTAssertEqual(results.map(\.succeeded), [false, false])
        XCTAssertEqual(try Data(contentsOf: file), Data([1]))
    }

    func testSecondItemBecomesBusy() async throws {
        let first = root.appendingPathComponent("first")
        let second = root.appendingPathComponent("second")
        for file in [first, second] { try Data([1]).write(to: file) }
        var handle: FileHandle?
        defer { try? handle?.close() }
        let results = await executor.execute(findings: [finding(first), finding(second)], dryRun: false) {
            if !FileManager.default.fileExists(atPath: first.path) {
                handle = try? FileHandle(forReadingFrom: second)
            }
            return ContextEnricher().snapshotOpenFiles()
        }
        XCTAssertEqual(results.map(\.succeeded), [true, false])
        XCTAssertNotNil(results.first?.observedDelta)
        XCTAssertNil(results.last?.observedDelta)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertEqual(try Data(contentsOf: second), Data([1]))
    }

    func testIgnoreAndNativeAllowlistAndInertExport() async throws {
        let file = root.appendingPathComponent("a'b\n$(echo test)")
        try Data([1]).write(to: file)
        let target = finding(file)
        let invalid = finding(file, action: .nativeCommand(executable: "/usr/bin/true", arguments: [], displayCommand: "test"))
        XCTAssertTrue(SafetyGuard().enforce(on: invalid).isBlockedBySafety)
        let script = executor.exportShellScript(for: [target])
        XCTAssertTrue(script.contains("printf"))
        XCTAssertEqual(ShellRunner.run(executable: "/bin/bash", arguments: ["-c", script]).exitCode, 0)
        XCTAssertEqual(try Data(contentsOf: file), Data([1]))
        ignore.savePaths([file.path])
        XCTAssertFalse(executor.exportShellScript(for: [target]).contains("printf"))
        let results = await executor.execute(findings: [target], dryRun: false)
        XCTAssertEqual(results.first?.succeeded, false)
        XCTAssertEqual(try Data(contentsOf: file), Data([1]))
    }
}

extension ExecutionBoundaryTests {
    func testInvalidExclusionsBlockActionsAndRemainIntact() throws {
        let config = URL(fileURLWithPath: ignore.filePath)
        let path = root.appendingPathComponent("cache").path
        XCTAssertFalse(ignore.isIgnored(path))
        for value in ["{", "[\"relative\"]", "[\"/a/../b\"]", "[\"\"]"] {
            let bytes = Data(value.utf8)
            try bytes.write(to: config)
            XCTAssertTrue(ignore.isIgnored(path))
            _ = ignore.add(path: path)
            _ = ignore.remove(path: path)
            XCTAssertEqual(try Data(contentsOf: config), bytes)
        }
        try FileManager.default.removeItem(at: config)
        try FileManager.default.createSymbolicLink(at: config, withDestinationURL: root.appendingPathComponent("missing"))
        XCTAssertTrue(ignore.isIgnored(path))
    }
}

extension ExecutionBoundaryTests {
    func testReviewCacheBlockedWhenCredentialsAppearAfterScan() async throws {
        let folder = root.appendingPathComponent("fsCachedData")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let item = Finding(path: folder.path, displayName: "HTTP", category: "cache", estimatedBytes: 1024,
                           risk: .review, source: .deterministicRule, explanation: "", consequence: "", action: .moveToTrash)
        try Data([1]).write(to: folder.appendingPathComponent("credentials.json"))
        let results = await executor.execute(findings: [item], dryRun: true) {
            .init(openPaths: [("/other", "test")])
        }
        XCTAssertEqual(results.first?.succeeded, false)
    }
}

extension ExecutionBoundaryTests {
    func testExcludedCacheAlsoProtectsParentsAndCaseVariants() throws {
        let path = root.appendingPathComponent("clang/ModuleCache").path
        ignore.savePaths([path])
        XCTAssertTrue(ignore.isIgnored(path.lowercased()))
        XCTAssertTrue(ignore.isIgnored(root.appendingPathComponent("clang").path))
        XCTAssertTrue(ignore.isIgnored(path + "/entry.pcm"))
        XCTAssertFalse(ignore.isIgnored(path + "Backup"))
        XCTAssertEqual(ignore.validatedPaths(), [path])
    }

    func testCorruptIgnoreListStopsExecutorBeforeMutation() async throws {
        let file = root.appendingPathComponent("cache")
        try Data([6]).write(to: file)
        try Data("[".utf8).write(to: URL(fileURLWithPath: ignore.filePath))
        let results = await executor.execute(findings: [finding(file)], dryRun: false)
        XCTAssertEqual(results.first?.succeeded, false)
        XCTAssertEqual(try Data(contentsOf: file), Data([6]))
    }
}
