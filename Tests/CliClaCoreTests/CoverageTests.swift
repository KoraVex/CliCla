import XCTest
@testable import CliClaCore

/// Space that an independent audit of a Mac found and CliCla missed or refused by mistake.
final class CoverageTests: XCTestCase {
    private let fm = FileManager.default
    private let home = "/private/tmp/" + UUID().uuidString
    private let scanner = DiskScanner()
    private let megabyte = 1024 * 1024
    override func setUpWithError() throws { try fm.createDirectory(atPath: home, withIntermediateDirectories: false) }
    override func tearDownWithError() throws { try fm.removeItem(atPath: home) }

    private func write(_ path: String, _ text: String) throws { try write(path, Data(text.utf8)) }
    private func write(_ path: String, megabytes: Int) throws { try write(path, Data(repeating: 7, count: megabytes * megabyte)) }
    private func write(_ path: String, _ data: Data) throws {
        let file = home + "/" + path
        try fm.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: file))
    }

    private func evaluate(nodes: [ScannedNode] = []) -> [String: RiskLevel] {
        let output = RulesEngine(rules: DefaultRules.builtInRules).evaluate(scannedNodes: nodes, scanner: scanner,
            enricher: ContextEnricher(), openFiles: .init(openPaths: [("/other", "test")]), appsGraph: .init(), home: home)
        XCTAssertFalse(output.findings.contains { $0.isSelected && $0.risk != .safe })
        return relative(output.findings)
    }

    private func relative(_ findings: [Finding]) -> [String: RiskLevel] {
        Dictionary(uniqueKeysWithValues: findings.map { (String($0.path.dropFirst(home.count + 1)), $0.risk) })
    }

    // MARK: False alarms

    private let tag = "Signature: 8a477f597d28d172789f06886806bc55\n# test"

    func testPackageNamesInATaggedCacheAreNotDatabases() throws {
        try write(".gradle/caches/transforms/androidx.sqlite/a", megabytes: 2)
        XCTAssertEqual(evaluate()[".gradle/caches"], .personal, "no tag")
        try write(".gradle/caches/CACHEDIR.TAG", "Signature: other")
        XCTAssertEqual(evaluate()[".gradle/caches"], .personal, "foreign tag")
        try write(".gradle/caches/CACHEDIR.TAG", tag)
        XCTAssertEqual(evaluate()[".gradle/caches"], .review)
        try write(".gradle/caches/release.p12", "key")
        XCTAssertEqual(evaluate()[".gradle/caches"], .personal, "keys still refuse")
    }

    func testTheTagMeansNothingOutsideKnownPlaces() throws {
        try write(".cache/pre-commit/db.db", megabytes: 2)
        try write(".cache/pre-commit/CACHEDIR.TAG", tag)
        XCTAssertEqual(evaluate()[".cache/pre-commit"], .personal)
    }

    func testOnlyAnEmptyGitFileIsAMarker() throws {
        for (name, content) in [("empty", ""), ("worktree", "gitdir: /somewhere")] {
            try write(name + "/.git", content)
            try write(name + "/file", "x")
        }
        try fm.createDirectory(atPath: home + "/repo/.git", withIntermediateDirectories: true)
        for (name, repository) in [("empty", false), ("worktree", true), ("repo", true)] {
            let path = home + "/" + name
            XCTAssertEqual(scanner.measurePath(path)?.containsRepository, repository, name)
            let identity = try XCTUnwrap(FileIdentity(path: path))
            XCTAssertEqual(DirectUnlink.check(path, expected: identity).0, !repository, name)
        }
    }

    // MARK: One pass

    func testAlsoMeasuredFoldersMatchASeparateWalk() throws {
        try write("a/b/c/d/e/file", megabytes: 1)
        try write("a/b/c/d/state.sqlite", "x")
        try write("a/b/c/other", megabytes: 1)
        try write("a/project/.git/HEAD", "x")
        let deep = home + "/a/b/c/d", shallow = home + "/a/b"
        var options = DiskScanner.Options(minTopLevelBytes: 0)
        let plain = scanner.scanRoots([home], options: options)
        options.alsoMeasure = [deep, shallow, home + "/missing"]
        options.collectRepositories = true
        let stats = scanner.scanRoots([home], options: options)
        XCTAssertEqual(stats.nodes, plain.nodes, "extra measurements must not change the report")
        XCTAssertEqual(stats.totalFiles, plain.totalFiles)
        XCTAssertEqual(Set(stats.measured.keys), [deep, shallow])
        for path in [deep, shallow] { XCTAssertEqual(stats.measured[path], scanner.measurePath(path)) }
        XCTAssertEqual(stats.repositories, [home + "/a/project"])
        XCTAssertTrue(plain.repositories.isEmpty)
    }

    // MARK: New places

    func testTemporaryFilesAreOfferedOnlyWhenIdleAndClean() throws {
        try write("tmp/old/a", megabytes: 12)
        try write("tmp/tool/s/session/build/a", megabytes: 12)
        try write("tmp/tool/s/session/data/app.db", megabytes: 12)
        try write("tmp/small/a", megabytes: 1)
        func scan(_ now: Date) -> [String: RiskLevel] {
            relative(TemporaryFiles.findings(roots: [home + "/tmp"], scanner: scanner, now: now))
        }
        XCTAssertTrue(scan(Date()).isEmpty)
        XCTAssertNil(scan(Date().addingTimeInterval(6 * 86_400))["tmp/old"], "a build of this week is still fresh")
        let later = Date().addingTimeInterval(8 * 86_400)
        XCTAssertEqual(scan(later), ["tmp/old": .review, "tmp/tool/s/session/build": .review])
        try write("tmp/fresh/a", megabytes: 101)
        XCTAssertEqual(scan(Date()), ["tmp/fresh": .personal], "a large fresh folder is shown but not offered")
    }

    func testUnknownCachesAreReviewedAndUpdatersNeedTime() throws {
        func node(_ path: String, privateState: Bool = false) throws -> ScannedNode {
            try fm.createDirectory(atPath: home + "/" + path, withIntermediateDirectories: true)
            return ScannedNode(path: home + "/" + path, name: (path as NSString).lastPathComponent,
                               allocatedBytes: 60 * 1024 * 1024, fileCount: 1, directoryCount: 0, isDirectory: true,
                               lastModified: Date(), containsPrivateState: privateState)
        }
        let result = evaluate(nodes: [
            try node("Library/Caches/tool"), try node(".cache/engine"), try node("Library/Caches/vault", privateState: true),
            try node("Library/Caches/com.apple.thing"), try node("Library/Caches/app.ShipIt")])
        XCTAssertEqual(result, ["Library/Caches/tool": .review, ".cache/engine": .review, "Library/Caches/vault": .personal])

        try write("Library/Caches/music-updater/update.zip", megabytes: 1)
        try write("Library/Caches/music-updater/pending/new.zip", megabytes: 1)
        try write("Library/Caches/notes-updater/diary.txt", megabytes: 1)
        func updaters(_ now: Date) -> [RiskLevel] { CacheCatalog.electronUpdaters(home: home, now: now).map(\.risk) }
        XCTAssertEqual(updaters(Date()), [.personal])
        XCTAssertEqual(updaters(Date().addingTimeInterval(25 * 3600)), [.review])
    }

    func testCaskInstallersAndUnfinishedBackups() throws {
        try write("Caskroom/reader/25.0/Reader.pkg", megabytes: 2)
        try write("Caskroom/reader/.metadata/25.0/Old.pkg", megabytes: 2)
        try write("Caskroom/editor/1.0/Editor.zip", megabytes: 2)
        let casks = SystemLeftovers.caskInstallers(roots: [home + "/Caskroom"], scanner: scanner, minBytes: 1)
        XCTAssertEqual(relative(casks), ["Caskroom/reader/25.0/Reader.pkg": .review])

        let started = Date().addingTimeInterval(-48 * 3600)
        func backup(_ name: String, _ state: String, manifest: Bool = false, date: Date) throws {
            try write("Backup/\(name)/Status.plist", try PropertyListSerialization.data(
                fromPropertyList: ["SnapshotState": state, "Date": date], format: .xml, options: 0))
            if manifest { try write("Backup/\(name)/Manifest.db", "x") }
        }
        try backup("broken", "uploading", date: started)
        try backup("running", "uploading", date: Date())
        try backup("complete", "finished", manifest: true, date: started)
        try backup("interrupted update", "uploading", manifest: true, date: started)
        let backups = SystemLeftovers.unfinishedBackups(root: home + "/Backup", scanner: scanner)
        XCTAssertEqual(relative(backups), ["Backup/broken": .personal])
        XCTAssertTrue(backups.allSatisfy(\.isBlockedBySafety))
    }

    func testServicesAreListedOnlyWithoutTheirDeveloper() throws {
        for label in ["com.gone.Cleaner.Agent", "com.present.helper", "com.apple.thing", "short"] {
            try write("Library/LaunchDaemons/\(label).plist",
                      try PropertyListSerialization.data(fromPropertyList: ["Label": label], format: .xml, options: 0))
        }
        let graph = InstalledAppsGraph(bundleIdentifiers: ["com.present.app"])
        let found = SystemLeftovers.orphanedServices(graph: graph, library: home + "/Library")
        XCTAssertEqual(relative(found), ["Library/LaunchDaemons/com.gone.Cleaner.Agent.plist": .personal])
        XCTAssertTrue(SystemLeftovers.orphanedServices(graph: .init(), library: home + "/Library").isEmpty)
    }

    func testGradleModuleBuildFolder() throws {
        try write("app/build.gradle.kts", "x")
        try write("app/build/out", megabytes: 1)
        try write("app/.cxx/out", megabytes: 1)
        try write("notes/build/out", megabytes: 1)
        let found = ProjectArtifactsScanner().scan(roots: [home], minBytes: 1).map { String($0.artifactPath.dropFirst(home.count + 1)) }
        XCTAssertEqual(found.sorted(), ["app/.cxx", "app/build"])
    }

    func testGameFolderBelongsToItsOnlyApp() throws {
        func app(_ path: String, _ id: String) throws {
            try write(path + "/Contents/Info.plist",
                      try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0))
        }
        try app("Apps/Game/Game.app", "org.example.game")
        try write("Apps/Game/data", megabytes: 3)
        try app("Apps/Unnamed/Unnamed.app", "")
        try write("Apps/Unnamed/data", megabytes: 1)
        try app("Apps/Suite/One.app", "org.example.one")
        try app("Apps/Suite/Two.app", "org.example.two")
        let found = AppUninstaller(scanner: scanner, homeDirectory: home, systemLibrary: home + "/System")
            .discoverInstalledApps(appDirectories: [home + "/Apps"])
        let folders = found.flatMap(\.relatedPaths).filter { $0.kind == "App Folder" }
        XCTAssertEqual(folders.map(\.path), [home + "/Apps/Game", home + "/Apps/Unnamed"])
        XCTAssertEqual(folders.first?.bytes, Int64(3 * megabyte))
        let unnamed = try XCTUnwrap(found.first { $0.bundleId.isEmpty })
        XCTAssertTrue(AppUninstaller().buildUninstallFindings(for: unnamed).isEmpty)
        let game = try XCTUnwrap(found.first { $0.bundleId == "org.example.game" })
        XCTAssertFalse(AppUninstaller().buildUninstallFindings(for: game).contains { $0.path.hasSuffix("/Game") && $0.isSelected })
    }

    // MARK: Worktrees

    func testWorktreeStates() throws {
        let repo = home + "/repo"
        try fm.createDirectory(atPath: repo, withIntermediateDirectories: false)
        func git(_ folder: String, _ arguments: String...) throws {
            let out = ShellRunner.run(executable: "/usr/bin/git", arguments: ["-C", folder, "-c", "user.name=t", "-c", "user.email=t@example.com",
                "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + arguments)
            XCTAssertEqual(out.exitCode, 0, out.stderr)
        }
        try git(repo, "init", "-q")
        try write("repo/file", "x")
        try git(repo, "add", ".")
        try git(repo, "commit", "-qm", "one")
        for name in ["merged", "dirty", "ahead", "locked", "gone"] { try git(repo, "worktree", "add", "-q", "-b", name, home + "/w/" + name) }
        try write("w/dirty/new", "x")
        try write("w/ahead/new", "x")
        try git(home + "/w/ahead", "add", ".")
        try git(home + "/w/ahead", "commit", "-qm", "two")
        try git(repo, "worktree", "lock", home + "/w/locked")
        try fm.removeItem(atPath: home + "/w/gone")

        let found = GitWorktrees.findings(repositories: [repo], scanner: scanner, openFiles: .init(openPaths: []), minBytes: 0)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: found.map { (($0.path as NSString).lastPathComponent, $0.explanation) }),
                       ["merged": GitWorktrees.State.merged.rawValue, "dirty": GitWorktrees.State.dirty.rawValue,
                        "ahead": GitWorktrees.State.unmerged.rawValue])
        XCTAssertTrue(found.allSatisfy { $0.risk == .personal && $0.isBlockedBySafety })
        let busy = GitWorktrees.findings(repositories: [repo], scanner: scanner,
            openFiles: .init(openPaths: [(home + "/w/merged/file", "editor")]), minBytes: 0)
        XCTAssertEqual(busy.first { $0.path.hasSuffix("/merged") }?.explanation, GitWorktrees.State.busy.rawValue)
    }
}
