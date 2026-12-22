import XCTest
@testable import CliClaCore

final class ReliabilityTests: XCTestCase {
    private var home = ""
    private let fm = FileManager.default

    override func setUpWithError() throws {
        let raw = fm.temporaryDirectory.appendingPathComponent("clicla-reliability-" + UUID().uuidString).path
        try fm.createDirectory(atPath: raw, withIntermediateDirectories: true)
        let real = try XCTUnwrap(realpath(raw, nil))
        defer { free(real) }
        home = String(cString: real)
    }

    override func tearDownWithError() throws { try fm.removeItem(atPath: home) }

    private func node(_ path: String, _ megabytes: Int64) -> ScannedNode {
        ScannedNode(path: path, name: (path as NSString).lastPathComponent, allocatedBytes: megabytes * 1_000_000,
                    fileCount: 1, directoryCount: 0, isDirectory: true, lastModified: Date())
    }

    // MARK: Duplicates

    func testClonesPromiseOnlyTheSpaceTheyGiveBack() throws {
        let size = 4_000_000
        let data = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
        func path(_ name: String) -> String { home + "/" + name }
        try data.write(to: URL(fileURLWithPath: path("a")))
        guard clonefile(path("a"), path("b"), 0) == 0 else { throw XCTSkip("The volume has no clones") }
        var groups = DuplicatesScanner().scan(roots: [home])
        XCTAssertEqual(groups.first?.files.count, 2)
        XCTAssertEqual(groups.first?.reclaimableBytes, 0, "Both names use the same blocks")

        // Two clones of each other next to an independent copy.
        try data.write(to: URL(fileURLWithPath: path("c")))
        groups = DuplicatesScanner().scan(roots: [home])
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.freedBytes(removing: [path("a")]), 0)
        XCTAssertEqual(group.freedBytes(removing: [path("a"), path("b")]), Int64(size))
        XCTAssertEqual(group.freedBytes(removing: [path("c")]), Int64(size))
        let pair = group.files.filter { $0.path != path("c") }
        let findings = DuplicatesScanner().buildRemovalFindings(for: pair, in: groups)
        XCTAssertEqual(findings.reduce(0) { $0 + $1.estimatedBytes }, Int64(size))
    }

    // MARK: Monitor

    func testGrowthIsAttributedToTheFolderThatGrew() {
        let previous: [String: Int64] = ["/h": 0, "/h/Library": 1_000_000_000, "/h/Library/Caches": 500_000_000,
                                         "/h/Library/Caches/app": 100_000_000]
        let current = [node("/h/Library", 6_000), node("/h/Library/Caches", 5_500), node("/h/Library/Caches/app", 5_100)]
        XCTAssertEqual(DiskMonitor.diffSnapshots(previous: previous, current: current).map(\.name), ["app"])
        // Growth of the parent beyond its listed folders is still reported, after the main cause.
        let loose = [node("/h/Library", 7_000), node("/h/Library/Caches", 5_500), node("/h/Library/Caches/app", 5_100)]
        XCTAssertEqual(DiskMonitor.diffSnapshots(previous: previous, current: loose).map(\.name), ["app", "Library"])
    }

    func testUnmeasuredFoldersAreNotCalledNew() {
        XCTAssertTrue(DiskMonitor.diffSnapshots(previous: [:], current: [node("/h/Movies", 9_000)]).isEmpty)
        XCTAssertEqual(DiskMonitor.diffSnapshots(previous: ["/h": 0], current: [node("/h/Movies", 9_000)]).count, 1)
    }

    func testSlowLeakAddsUpWithinADay() {
        var trend = FreeSpaceTrend()
        let start = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(trend.add(100_000, at: start), 0)
        var drop: Int64 = 0
        for step in 1...10 { drop = trend.add(100_000 - Int64(step) * 500, at: start + Double(step) * 900) }
        XCTAssertEqual(drop, 5_000)
        trend.restart()
        XCTAssertEqual(trend.add(94_900, at: start + 11 * 900), 100)
        XCTAssertEqual(trend.add(90_000, at: start + 3 * 86_400), 0, "Yesterday's losses are over")
    }

    func testSnapshotForgetsDeletedFolders() async {
        let store = ScanCacheStore(databasePath: home + "/cache.sqlite")
        await store.saveSnapshots([node("/h/old", 100), node("/h/kept", 100)], roots: ["/h"])
        await store.saveSnapshots([node("/hx/other", 100)], roots: ["/hx"])
        await store.saveSnapshots([node("/h/kept", 200)], roots: ["/h"])
        let known = await store.loadPreviousBytes()
        XCTAssertEqual(known, ["/h": 0, "/h/kept": 200_000_000, "/hx": 0, "/hx/other": 100_000_000])
    }

    // MARK: Commands

    func testTimedOutCommandIsReallyOver() throws {
        let file = home + "/pid"
        let start = Date()
        // Ignores the polite request, so only a forced stop ends it.
        let out = ShellRunner.run(executable: "/bin/bash",
            arguments: ["-c", "trap '' TERM; echo $$ > '\(file)'; while :; do :; done"], timeoutSeconds: 0.5)
        XCTAssertEqual(out.exitCode, ShellRunner.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 8)
        let text = try String(contentsOfFile: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(kill(try XCTUnwrap(pid_t(text)), 0), -1)
    }

    // MARK: Scans

    func testDockerDiskIsShownButNotRemovable() async throws {
        let folder = home + "/Library/Containers/com.docker.docker/Data/vms/0/data"
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data(count: 60_000_000).write(to: URL(fileURLWithPath: folder + "/Docker.raw"))
        let scanner = VMImagesScanner()
        let disk = try XCTUnwrap(scanner.scan(homeDirectory: home).first)
        XCTAssertFalse(disk.isRemovable)
        let executor = ActionExecutor(auditLogger: AuditLogger(logFilePath: home + "/audit"),
                                      ignoreStore: IgnoreListStore(filePath: home + "/ignore.json"))
        let result = await executor.execute(findings: [scanner.buildRemovalFinding(for: disk)], dryRun: true) {
            .init(openPaths: [("/other", "test")])
        }
        XCTAssertEqual(result.first?.succeeded, false)
    }

    func testCancelledScansReturnNothing() throws {
        for name in ["a", "b"] { try Data(count: 2_000_000).write(to: URL(fileURLWithPath: home + "/" + name)) }
        XCTAssertFalse(DuplicatesScanner().scan(roots: [home]).isEmpty)
        XCTAssertFalse(LargeFilesScanner().scan(roots: [home], minBytes: 1_000_000).isEmpty)
        let token = ScanCancellationToken()
        token.cancel()
        XCTAssertTrue(DuplicatesScanner().scan(roots: [home], token: token).isEmpty)
        XCTAssertTrue(LargeFilesScanner().scan(roots: [home], minBytes: 1_000_000, token: token).isEmpty)
        XCTAssertTrue(ProjectArtifactsScanner().scan(roots: [home], minBytes: 0, token: token).isEmpty)
    }

    func testICloudFilesAreNotDownloadedByReading() {
        XCTAssertTrue(CloudPolicy.keepFilesInCloud())
        XCTAssertEqual(getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS),
                       IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    // MARK: Updates

    func testUpdateMustContainThePromisedNewerVersion() throws {
        func app(_ id: String, _ version: String) throws -> String {
            let path = home + "/" + UUID().uuidString + "/CliCla.app"
            try fm.createDirectory(atPath: path + "/Contents", withIntermediateDirectories: true)
            let info: NSDictionary = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version]
            try info.write(to: URL(fileURLWithPath: path + "/Contents/Info.plist"))
            return path
        }
        let good = try app("com.clicla.app", "1.17.0")
        XCTAssertNil(GitHubReleaseUpdater.mismatch(app: good, tag: "v1.17.0", installed: "1.16.1"))
        XCTAssertNil(GitHubReleaseUpdater.mismatch(app: good, tag: "v1.17.0", installed: nil))
        XCTAssertNotNil(GitHubReleaseUpdater.mismatch(app: good, tag: "v1.18.0", installed: "1.16.1"), "An old archive under a new name")
        XCTAssertNotNil(GitHubReleaseUpdater.mismatch(app: good, tag: "v1.17.0", installed: "1.17.0"))
        XCTAssertNotNil(GitHubReleaseUpdater.mismatch(app: try app("com.other", "1.17.0"), tag: "v1.17.0", installed: "1.16.1"))
        XCTAssertNotNil(GitHubReleaseUpdater.mismatch(app: home, tag: "v1.17.0", installed: "1.16.1"))
    }
}
