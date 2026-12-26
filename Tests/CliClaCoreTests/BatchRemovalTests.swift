import XCTest
@testable import CliClaCore

final class BatchRemovalTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func finding(_ url: URL) -> Finding {
        .manualTrash(path: url.path, name: url.lastPathComponent, category: "test", bytes: 1, explanation: "",
                     identity: FileIdentity(path: url.path))
    }

    func testCommandsEndWithoutPollingAndStillTimeOut() {
        let clock = ContinuousClock()
        let quick = clock.measure { for _ in 0..<20 { XCTAssertEqual(ShellRunner.run(executable: "/usr/bin/true", arguments: []).exitCode, 0) } }
        XCTAssertLessThan(quick, .milliseconds(900), "A 50 ms pause per command makes large batches look frozen")
        let slow = ShellRunner.run(executable: "/bin/sleep", arguments: ["20"], timeoutSeconds: 0.2)
        XCTAssertEqual(slow.exitCode, ShellRunner.timedOut)
    }

    func testBatchReportsProgressAndStops() async throws {
        let dir = try folder(), log = try folder()
        let items = try (0..<5).map { index -> Finding in
            let url = dir.appendingPathComponent("\(index)")
            try Data([1]).write(to: url)
            return finding(url)
        }
        let executor = ActionExecutor(auditLogger: AuditLogger(logFilePath: log.path + "/audit.jsonl"),
                                      ignoreStore: IgnoreListStore(filePath: log.path + "/ignore.json"))
        let token = ScanCancellationToken()
        let results = await executor.execute(findings: items, dryRun: true, token: token) { if $0 == 2 { token.cancel() } }
        XCTAssertEqual(results.map(\.succeeded), [true, true], "The rest of a stopped batch stays untouched")
    }

    /// The remembered state of a checkout never covers questions about the file itself.
    func testRepositoryMemoStillChecksEveryFile() throws {
        let dir = try folder()
        func git(_ args: String...) {
            let out = ShellRunner.run(executable: "/usr/bin/git", arguments: ["-C", dir.path, "-c", "user.name=t", "-c", "user.email=t@t"] + args)
            XCTAssertEqual(out.exitCode, 0, out.stderr)
        }
        git("init", "-q")
        try Data("out/\n".utf8).write(to: dir.appendingPathComponent(".gitignore"))
        try Data("a".utf8).write(to: dir.appendingPathComponent("tracked"))
        git("add", "."); git("commit", "-qm", "x"); git("update-ref", "refs/remotes/origin/main", "HEAD")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("out"), withIntermediateDirectories: false)
        try Data("b".utf8).write(to: dir.appendingPathComponent("out/file"))
        let memo = RepositoryMemo()
        XCTAssertFalse(ContextEnricher.protectedByRepository(dir.path + "/out/file", memo: memo))
        XCTAssertTrue(ContextEnricher.protectedByRepository(dir.path + "/tracked", memo: memo))
        try Data("new".utf8).write(to: dir.appendingPathComponent("tracked"))
        XCTAssertTrue(ContextEnricher.protectedByRepository(dir.path + "/out/file"), "A new batch sees unsaved work")
    }

    func testDuplicatesHaveNoHiddenLimitAndOneChangedFileDoesNotBlockTheRest() throws {
        let dir = try folder()
        let deep = dir.appendingPathComponent((0..<12).map { "d\($0)" }.joined(separator: "/"))
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        for index in 0..<200 {
            let data = Data("content \(index)".utf8)
            try data.write(to: dir.appendingPathComponent("\(index)"))
            try data.write(to: deep.appendingPathComponent("\(index)"))
        }
        let scanner = DuplicatesScanner()
        let groups = scanner.scan(roots: [dir.path], minBytes: 1)
        XCTAssertEqual(groups.count, 200)
        let extras = groups.flatMap(\.extraCopies)
        XCTAssertEqual(scanner.removable(extras, from: groups).count, 200)
        try Data("changed 000".utf8).write(to: URL(fileURLWithPath: extras[0].path))
        let kept = try XCTUnwrap(groups.first { $0.files.contains { $0.path == extras[1].path } }?.files.first(where: \.isSuggestedKeep))
        try Data("changed 000".utf8).write(to: URL(fileURLWithPath: kept.path))
        let good = scanner.removable(extras, from: groups)
        XCTAssertEqual(Set(good.map(\.path)), Set(extras.dropFirst(2).map(\.path)), "Changed file and group without a true copy are left out")
        XCTAssertFalse(scanner.canRemove(extras, from: groups))
        let token = ScanCancellationToken()
        token.cancel()
        XCTAssertTrue(scanner.removable(extras, from: groups, token: token).isEmpty)
    }
}

extension DuplicatesScanner {
    /// All or nothing: every chosen file must pass `removable`.
    func canRemove(_ items: [DuplicateFileItem], from groups: [DuplicateGroup]) -> Bool {
        !items.isEmpty && removable(items, from: groups).count == items.count
    }
}
