import XCTest
@testable import CliClaCore

/// Mistakes found by reviewing the coverage and freshness work. Each test failed before its fix.
final class ReviewFindingsTests: XCTestCase {
    private let fm = FileManager.default
    private let home = "/private/tmp/" + UUID().uuidString
    private let scanner = DiskScanner()
    override func setUpWithError() throws { try fm.createDirectory(atPath: home, withIntermediateDirectories: false) }
    override func tearDownWithError() throws { try fm.removeItem(atPath: home) }

    private func write(_ path: String, _ text: String = "x") throws { try write(path, Data(text.utf8)) }
    private func write(_ path: String, _ data: Data) throws {
        let file = home + "/" + path
        try fm.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: file))
    }

    private func git(_ folder: String, _ arguments: String...) throws {
        let out = ShellRunner.run(executable: "/usr/bin/git", arguments: ["-C", home + "/" + folder, "-c", "user.name=t",
            "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + arguments)
        XCTAssertEqual(out.exitCode, 0, out.stderr)
    }

    /// `status.showUntrackedFiles=no` hides new files from `git status`. They are still unsaved work.
    func testNewFilesHiddenBySettingsStillCount() throws {
        try write("origin/.keep")
        try git("origin", "init", "-q", "--bare")
        try write("app/.gitignore", "build\n")
        try git("app", "init", "-q")
        try git("app", "add", ".")
        try git("app", "commit", "-qm", "one")
        try git("app", "remote", "add", "origin", home + "/origin")
        try git("app", "push", "-q", "origin", "HEAD")
        try git("app", "worktree", "add", "-q", home + "/copy")
        try git("app", "config", "status.showUntrackedFiles", "no")
        try write("app/build/out")
        XCTAssertFalse(ContextEnricher.protectedByRepository(home + "/app/build"))
        XCTAssertEqual(GitWorktrees.state(of: home + "/copy", repository: home + "/app"), .merged)

        try write("app/idea.swift")
        try write("copy/idea.swift")
        XCTAssertTrue(ContextEnricher.protectedByRepository(home + "/app/build"))
        XCTAssertEqual(GitWorktrees.state(of: home + "/copy", repository: home + "/app"), .dirty)
        let node = try XCTUnwrap(scanner.measurePath(home + "/app"))
        XCTAssertTrue(ContextEnricher().enrich(node: node, openFiles: .init(openPaths: [])).isGitDirty)
    }

    func testShortDatesAreNotVersions() {
        for name in ["photos 10.12.25.zip", "photos 25.12.10.zip"] { XCTAssertNil(VersionedName(name), name) }
        for name in ["tool-1.12.25.zip", "macOS 10.15.07.dmg", "tool-10.12.zip"] { XCTAssertNotNil(VersionedName(name), name) }
    }

    /// `git grep -o` prints matches that do not overlap, so one name can swallow the beginning of another.
    func testANameHiddenByItsNeighbourIsStillMentioned() throws {
        try write("app/Makefile", "unpack cache/foo-1.2.3.zip")
        let project = ProjectIdentity(root: home + "/app", mainCheckout: nil)
        let registry = ProjectRegistry(entries: [.init(project: project, folders: [], lastActivity: Date())])
        let found = try XCTUnwrap(registry.mentions(of: ["cache/foo", "foo-1.2.3.zip", "absent-1.0.zip"]))
        XCTAssertEqual(Set(found.keys), ["cache/foo", "foo-1.2.3.zip"])
    }

    /// Unpacking and `cp -p` keep the old dates. What arrived today is not a leftover.
    func testAFreshCopyWithOldDatesIsNotIdle() throws {
        try write("tmp/unpacked/a", Data(repeating: 7, count: 12 << 20))
        for path in ["tmp/unpacked/a", "tmp/unpacked"] {
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: home + "/" + path)
        }
        func offered(_ now: Date) -> Int { TemporaryFiles.findings(roots: [home + "/tmp"], scanner: scanner, now: now).count }
        XCTAssertEqual(offered(Date()), 0)
        XCTAssertEqual(offered(Date().addingTimeInterval(8 * 86_400)), 1)
    }

    /// Command line tools have no app. Their service is not a leftover while the program is in place.
    func testAServiceWithItsProgramIsNotALeftover() throws {
        let tool = home + "/local/libexec/tunnel", helper = home + "/Library/PrivilegedHelperTools/com.gone.helper"
        try write("local/libexec/tunnel")
        try write("Library/PrivilegedHelperTools/com.gone.helper")
        for (label, command) in [("com.present.tunnel", [tool, "run"]), ("com.script.tunnel", ["/bin/sh", tool]),
                                 ("com.gone.helper", [helper]), ("com.missing.tool", ["/bin/sh", home + "/local/none"])] {
            try write("Library/LaunchDaemons/\(label).plist", try PropertyListSerialization.data(
                fromPropertyList: ["Label": label, "ProgramArguments": command], format: .xml, options: 0))
        }
        let found = SystemLeftovers.orphanedServices(graph: .init(bundleIdentifiers: ["org.other.app"]), library: home + "/Library")
        XCTAssertEqual(found.map { ($0.path as NSString).lastPathComponent }, ["com.gone.helper.plist", "com.missing.tool.plist"])
    }

    /// What cannot be read may have been edited yesterday.
    func testAProjectWithAnUnreadableFolderIsNotCalledInactive() throws {
        try write("app/src/main.c")
        let long = Date(timeIntervalSince1970: 1_600_000_000)
        for path in ["app/src/main.c", "app/src", "app"] { try fm.setAttributes([.modificationDate: long], ofItemAtPath: home + "/" + path) }
        func days() -> Int {
            Freshness.days(since: ProjectArtifactsScanner().projectLastActivityDate(projectPath: home + "/app", fallback: long), now: Date())
        }
        XCTAssertGreaterThan(days(), 365)
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: home + "/app/src")
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home + "/app/src") }
        XCTAssertEqual(days(), 0)
    }
}
