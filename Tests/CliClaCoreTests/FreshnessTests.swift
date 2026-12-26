import XCTest
@testable import CliClaCore

/// Current, outdated or unsure: for any project, without knowing its name.
final class FreshnessTests: XCTestCase {
    private let fm = FileManager.default
    private let home = "/private/tmp/" + UUID().uuidString
    private let scanner = DiskScanner()
    private let day: TimeInterval = 86_400
    override func setUpWithError() throws { try fm.createDirectory(atPath: home, withIntermediateDirectories: false) }
    override func tearDownWithError() throws { try fm.removeItem(atPath: home) }

    private func write(_ path: String, _ text: String = "x", megabytes: Int = 0, daysAgo: Double = 0) throws {
        let file = home + "/" + path
        try fm.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try (megabytes > 0 ? Data(repeating: 7, count: megabytes << 20) : Data(text.utf8)).write(to: URL(fileURLWithPath: file))
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-daysAgo * day)], ofItemAtPath: file)
    }

    private func git(_ folder: String, _ arguments: String...) throws {
        let out = ShellRunner.run(executable: "/usr/bin/git", arguments: ["-C", home + "/" + folder, "-c", "user.name=t",
            "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + arguments)
        XCTAssertEqual(out.exitCode, 0, out.stderr)
    }

    private func registry() -> ProjectRegistry {
        var options = DiskScanner.Options(minTopLevelBytes: 0)
        options.collectProjectsInHome = home
        return .build(folders: scanner.scanRoots([home], options: options).projectFolders, home: home)
    }

    private func finding(_ path: String, category: String = "Кэш", risk: RiskLevel = .review) -> Finding {
        Finding(path: home + "/" + path, displayName: "x", category: category, estimatedBytes: 1, risk: risk,
                source: .deterministicRule, explanation: "", consequence: "", action: .moveToTrash)
    }

    private func review(_ findings: [Finding], registry: ProjectRegistry = .init(), changed: [String: Double] = [:]) -> [String: Freshness] {
        let dates = Dictionary(uniqueKeysWithValues: changed.map { (home + "/" + $0.key, Date().addingTimeInterval(-$0.value * day)) })
        let result = FreshnessReview(registry: registry, scanner: scanner, home: home, minBytes: 1).apply(to: findings, changed: dates)
        return Dictionary(uniqueKeysWithValues: result.compactMap { item in
            item.freshness.map { (String(item.path.dropFirst(home.count + 1)), $0) } })
    }

    // MARK: Versions

    func testVersionsAreComparedOnlyWithinOneFamily() {
        let families = VersionFamilies(["tool-1.9.0.tar", "tool-1.10.0.tar", "other-0.1.tar", "tool-1.8", "backup-2026.12.01.tar",
                                        "backup-2026.12.02.tar", "0123456789abcdef-lib-2.0.zip", "fedcba9876543210-lib-2.1.zip"]
            .map { ($0, false) } + [("tool-1.0.0.tar", true)])
        XCTAssertEqual(families.older.mapValues(\.label), ["tool-1.9.0.tar": "1.10.0", "0123456789abcdef-lib-2.0.zip": "2.1"])
        XCTAssertEqual(families.newest, ["tool-1.10.0.tar", "fedcba9876543210-lib-2.1.zip"])
    }

    // MARK: Project borders

    func testProjectBordersForAnyStack() throws {
        try write("work/app/.git/HEAD")
        try write("work/app/mobile/pubspec.yaml")
        try write("work/shop/package.json", #"{"workspaces": ["packages/*"]}"#)
        try write("work/shop/packages/cart/package.json", "{}")
        try write("work/tool/go.mod")
        try write("work/tool/node_modules/lib/package.json", "{}")
        try write("work/notes/todo.txt")
        try write("Library/Caches/thing/package.json", "{}")
        try write(".hidden/package.json", "{}")
        XCTAssertEqual(registry().entries.map { String($0.project.root.dropFirst(home.count + 1)) }, ["work/app", "work/shop", "work/tool"])
        XCTAssertNil(ProjectIdentity.locate(home + "/work/notes", home: home))
    }

    func testAWorktreeKnowsItsMainCheckout() throws {
        try write("app/go.mod")
        try git("app", "init", "-q")
        try git("app", "add", ".")
        try git("app", "commit", "-qm", "x")
        try git("app", "worktree", "add", "-q", home + "/copies/idea")
        let project = try XCTUnwrap(ProjectIdentity.locate(home + "/copies/idea", home: home))
        XCTAssertEqual(project.mainCheckout, home + "/app")
        XCTAssertEqual(project.name, "app · idea")
    }

    // MARK: Verdicts

    func testOldVersionIsOutdatedUnlessALiveProjectMentionsIt() throws {
        for version in ["1.0.0", "1.1.0", "1.2.0"] { try write("tmp/bundle-\(version).tar", daysAgo: version == "1.2.0" ? 1 : 5) }
        let items = ["1.0.0", "1.1.0", "1.2.0"].map { finding("tmp/bundle-\($0).tar") }
        XCTAssertEqual(review(items).mapValues(\.state),
                       ["tmp/bundle-1.0.0.tar": .outdated, "tmp/bundle-1.1.0.tar": .outdated, "tmp/bundle-1.2.0.tar": .current])

        try write("code/app/Makefile", "install bundle-1.1.0.tar")
        try write("code/app/docs/archive/old.md", "bundle-1.0.0.tar")
        let marks = review(items, registry: registry())
        XCTAssertEqual(marks["tmp/bundle-1.0.0.tar"]?.state, .outdated, "archives describe the past")
        XCTAssertEqual(marks["tmp/bundle-1.1.0.tar"], Freshness(.unsure, "Похоже на старое, но упоминается в проекте app."))
    }

    func testAnOlderVersionMadeLaterIsADoubt() throws {
        try write("tmp/app-1.4.9.zip")
        try write("tmp/app-2.0.0.zip", daysAgo: 9)
        XCTAssertEqual(review([finding("tmp/app-1.4.9.zip")])["tmp/app-1.4.9.zip"]?.state, .unsure)
    }

    func testAFailedSearchNeverConfirmsOutdated() throws {
        let gone = ProjectIdentity(root: home + "/missing", mainCheckout: nil)
        let broken = ProjectRegistry(entries: [.init(project: gone, folders: [], lastActivity: Date())])
        try write("cache/tool-data/a")
        XCTAssertEqual(review([finding("cache/tool-data")], changed: ["cache/tool-data": 90])["cache/tool-data"]?.state, .outdated)
        XCTAssertEqual(review([finding("cache/tool-data")], registry: broken, changed: ["cache/tool-data": 90])["cache/tool-data"]?.state, .unsure)
    }

    func testOldVersionsInsideACurrentCacheAreSingledOut() throws {
        try write("Library/Caches/kit/dl/kit-1.0.zip", daysAgo: 3)
        try write("Library/Caches/kit/dl/kit-2.0.zip")
        try write("Library/Caches/kit/dl/0123456789abcdef-app.zip", daysAgo: 3)
        try write("Library/Caches/kit/dl/fedcba9876543210-app.zip")
        let marks = review([finding("Library/Caches/kit")], changed: ["Library/Caches/kit": 0]).mapValues(\.state)
        XCTAssertEqual(marks, ["Library/Caches/kit": .current, "Library/Caches/kit/dl/kit-1.0.zip": .outdated,
                               "Library/Caches/kit/dl/0123456789abcdef-app.zip": .unsure])
    }

    func testGradleVersionsAreCheckedAgainstProjects() throws {
        try write("code/app/gradlew")
        try write("code/app/build.gradle")
        try write("code/app/gradle/wrapper/gradle-wrapper.properties", "distributionUrl=https\\://services.gradle.org/distributions/gradle-9.1-bin.zip")
        for version in ["7.0", "8.0", "8.5", "9.1", "modules-2"] { try write(".gradle/caches/\(version)/a", daysAgo: version == "8.0" ? 1 : 90) }
        for version in ["7.0", "8.0", "8.5", "9.1"] {
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-(version == "8.0" ? 1 : 90) * day)], ofItemAtPath: home + "/.gradle/caches/" + version)
        }
        let found = registry()
        XCTAssertEqual(found.gradleVersions, ["9.1"])
        let known = ProjectRegistry(entries: found.entries, gradleVersions: found.gradleVersions, worktreeGradleVersions: ["8.5", "9.1"])
        let marks = review([finding(".gradle/caches")], registry: known, changed: [".gradle/caches": 0]).mapValues(\.state)
        XCTAssertEqual(marks, [".gradle/caches": .current, ".gradle/caches/7.0": .outdated, ".gradle/caches/8.0": .unsure, ".gradle/caches/8.5": .unsure])
    }

    func testOldReleasesOfAProjectStayADoubt() throws {
        try write("code/app/Package.swift")
        try write("code/app/dist/App-1.0.0.dmg", daysAgo: 200)
        try write("code/app/dist/App-1.1.0.dmg", daysAgo: 100)
        XCTAssertEqual(review([], registry: registry()).mapValues(\.state), ["code/app/dist/App-1.0.0.dmg": .unsure])
    }

    // MARK: Selection

    func testAPartIsNotRemovedTwiceWithItsFolder() {
        let folder = finding("a/cache"), part = finding("a/cache/8.7"), other = finding("a/cache-2")
        XCTAssertEqual([part, folder, other].withoutNested.map(\.id), [folder.id, other.id])
        XCTAssertEqual([part].withoutNested.map(\.id), [part.id])
        XCTAssertEqual([part, folder, other].estimatedFootprint, 2, "a part is not counted twice")
        XCTAssertEqual(EnglishText.translate("Кэш Gradle · 8.7"), "Gradle cache · 8.7")
    }

    func testSelectAllTakesOnlySafeAndOutdated() {
        func allows(_ state: Freshness.State?, risk: RiskLevel = .review, blocked: Bool = false) -> Bool {
            var item = finding("x", risk: risk)
            item.freshness = state.map { Freshness($0, "") }
            item.isBlockedBySafety = blocked
            return item.allowsBulkSelection
        }
        XCTAssertEqual([allows(.outdated), allows(.current), allows(.unsure), allows(nil), allows(nil, risk: .safe)], [true, false, false, false, true])
        XCTAssertFalse(allows(.outdated, blocked: true))
        XCTAssertFalse(allows(.outdated, risk: .personal))
    }

    /// Dates every file of the project and its Git folder, as if nobody touched it since.
    private func age(_ folder: String, days: Double) throws {
        let root = home + "/" + folder
        for path in try [root] + fm.subpathsOfDirectory(atPath: root).map({ root + "/" + $0 }) {
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-days * day)], ofItemAtPath: path)
        }
    }

    func testUnpublishedCommitsCloseEverythingButAnOldBuild() async throws {
        try write("app/package.json", "{}")
        try write("app/.gitignore", "node_modules\nsecret-notes\n")
        try write("app/node_modules/lib/index.js", megabytes: 1)
        try write("app/secret-notes/a")
        try git("app", "init", "-q")
        try git("app", "add", ".")
        try git("app", "commit", "-qm", "local only")
        let build = home + "/app/node_modules"
        let executor = ActionExecutor(auditLogger: AuditLogger(logFilePath: home + "/audit"))
        func scanned() throws -> ProjectArtifactRecord {
            try XCTUnwrap(ProjectArtifactsScanner().scan(roots: [home + "/app"], minBytes: 1).first)
        }
        func accepts(_ item: Finding) async -> Bool? {
            await executor.execute(findings: [item], dryRun: true, snapshot: { .init(openPaths: [("/other", "test")]) }).first?.succeeded
        }
        XCTAssertTrue(try scanned().isProtected, "a fresh build")

        try age("app", days: 90)
        let old = try scanned()
        XCTAssertFalse(old.isProtected)
        XCTAssertTrue(old.allowsBulkSelection)
        let item = ProjectArtifactsScanner().buildRemovalFinding(for: old)
        let accepted = await accepts(item)
        XCTAssertEqual(accepted, true)

        for path in ["app/package.json", "app/secret-notes", "app/node_modules/lib"] {
            let other = await accepts(finding(path))
            XCTAssertEqual(other, false, path + " is not a build folder")
        }
        let permanent = await accepts(Finding(path: build, displayName: "x", category: "", estimatedBytes: 1, risk: .review,
            source: .deterministicRule, explanation: "", consequence: "", action: .directUnlink))
        XCTAssertEqual(permanent, false, "only the Trash")

        try write("app/src/new.js")
        let dirty = await accepts(item)
        XCTAssertEqual(dirty, false, "unsaved work")
        try git("app", "add", ".")
        try git("app", "commit", "-qm", "work resumed")
        let resumed = await accepts(item)
        XCTAssertEqual(resumed, false, "the project came back to life after the scan")

        try age("app", days: 90)
        try write("app/draft.txt", daysAgo: 90)
        XCTAssertTrue(try scanned().isProtected, "old unsaved edits still close it")
    }

    func testBuildFoldersFollowTheWholeProject() {
        func state(_ processes: [String] = [], module: Int, project: Int, folder: Int = 500) -> Freshness.State {
            ProjectArtifactsScanner.freshness(processes: processes, module: module, project: project, folder: folder).state
        }
        XCTAssertEqual(state(["Xcode"], module: 300, project: 300), .current)
        XCTAssertEqual(state(module: 3, project: 3), .current)
        XCTAssertEqual(state(module: 300, project: 3), .unsure, "a quiet module of a live project")
        XCTAssertEqual(state(module: 300, project: 300, folder: 2), .current, "built two days ago")
        XCTAssertEqual(state(module: 30, project: 30), .unsure)
        XCTAssertEqual(state(module: 90, project: 90), .outdated)
    }
}
