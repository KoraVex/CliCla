import XCTest
@testable import CliClaCore

/// Folders that look like caches but hold something the user cannot download again.
final class DataProtectionTests: XCTestCase {
    let fm = FileManager.default
    let home = "/private/tmp/" + UUID().uuidString
    override func setUpWithError() throws { try fm.createDirectory(atPath: home, withIntermediateDirectories: false) }
    override func tearDownWithError() throws { try fm.removeItem(atPath: home) }

    private func write(_ path: String, bytes: Int = 1_300_000, age days: Double = 0) throws {
        let file = home + "/" + path
        try fm.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: URL(fileURLWithPath: file))
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-days * 86_400)], ofItemAtPath: file)
    }

    private func findings(nodes: [ScannedNode] = [], rules: [CleanupRule] = DefaultRules.builtInRules) -> RulesEngine.EvaluationOutput {
        RulesEngine(rules: rules).evaluate(scannedNodes: nodes, scanner: DiskScanner(), enricher: ContextEnricher(),
            openFiles: .init(openPaths: [("/other", "test")]), appsGraph: InstalledAppsGraph(), home: home)
    }

    private func risks(_ output: RulesEngine.EvaluationOutput) -> [String: RiskLevel] {
        Dictionary(uniqueKeysWithValues: output.findings.map { (String($0.path.dropFirst(home.count + 1)), $0.risk) })
    }

    func testJetBrainsHistoryAndDartToolsAreNeverOffered() throws {
        let ide = "Library/Caches/JetBrains/IntelliJIdea2026.2/"
        try write(ide + "caches/a")
        try write(ide + "index/b")
        try write(ide + "LocalHistory/changes.storageData", bytes: 60_000_000)
        try write(".pub-cache/hosted/pub.dev/pkg/a")
        try write(".pub-cache/bin/tool")
        XCTAssertEqual(risks(findings()), [ide + "caches": .safe, ide + "index": .safe, ".pub-cache/hosted": .safe])

        // With no cache part left the whole folder must not reach the AI list either.
        try fm.removeItem(atPath: home + "/" + ide + "caches")
        try fm.removeItem(atPath: home + "/" + ide + "index")
        let whole = try XCTUnwrap(DiskScanner().measurePath(home + "/Library/Caches/JetBrains"))
        let output = findings(nodes: [whole])
        XCTAssertTrue(output.grayZoneNodes.isEmpty)
        XCTAssertEqual(output.findings.first { $0.path == whole.path }?.risk, .personal)
    }

    func testExportedRulesCannotBringTheWholeFoldersBack() {
        let old = ["Library/Caches/JetBrains", ".pub-cache"].map {
            CleanupRule(id: $0, relativePath: $0, displayName: $0, category: "", risk: .safe, explanation: "", consequence: "")
        }
        let paths = DefaultRules.constrained(old).map(\.relativePath)
        XCTAssertFalse(paths.contains("Library/Caches/JetBrains"))
        XCTAssertFalse(paths.contains(".pub-cache"))
        XCTAssertTrue(paths.contains(".pub-cache/hosted"))
    }

    func testSpotifyIsProtectedOnlyWithDownloads() throws {
        let index = "Library/Application Support/Spotify/PersistentCache/Storage/offline.bnk"
        try write(CacheCatalog.spotify + "/Data/a.file")
        try write(index, bytes: 200)
        XCTAssertEqual(risks(findings())[CacheCatalog.spotify], .review)
        try write(index, bytes: 4096)
        XCTAssertEqual(risks(findings())[CacheCatalog.spotify], .personal)
    }

    func testCacheReachedThroughALinkIsNotOffered() throws {
        try write("dotfiles/yarn/berry/cache/a")
        try fm.createSymbolicLink(atPath: home + "/.yarn", withDestinationPath: home + "/dotfiles/yarn")
        XCTAssertNil(risks(findings())[".yarn/berry/cache"])
        try fm.removeItem(atPath: home + "/.yarn")
        try write(".yarn/berry/cache/a")
        XCTAssertEqual(risks(findings())[".yarn/berry/cache"], .safe)
    }

    func testModelStoreIsKnownByItsShape() throws {
        for folder in ["Models/ollama/blobs", "Models/plain/blobs"] {
            try write(folder + "/sha256-1", bytes: 3_000_000)
            try write(folder + "/sha256-2", bytes: 3_000_000)
        }
        try write("Models/ollama/manifests/library", bytes: 10)
        let large = LargeFilesScanner().scan(roots: [home], minBytes: 1_000_000).map(\.path)
        XCTAssertEqual(Set(large), [home + "/Models/plain/blobs/sha256-1", home + "/Models/plain/blobs/sha256-2"])
        let copies = DuplicatesScanner().scan(roots: [home], minBytes: 1_000_000).flatMap(\.files).map(\.path)
        XCTAssertEqual(Set(copies), Set(large))
    }

    func testFolderAndProgramOfARunningProcessAreInUse() throws {
        let project = home + "/project"
        try fm.createDirectory(atPath: project + "/bin", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: home + "/idle", withIntermediateDirectories: false)
        let program = project + "/bin/probe"
        try fm.copyItem(atPath: "/bin/sleep", toPath: program)
        func busy(_ path: String) -> Bool {
            !ContextEnricher().snapshotOpenFiles().processesUsing(prefix: path).isEmpty
        }
        func run(_ executable: String, in folder: String) throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = ["30"]
            process.currentDirectoryURL = URL(fileURLWithPath: folder)
            try process.run()
            return process
        }
        let shell = try run("/bin/sleep", in: project)
        XCTAssertTrue(busy(project))
        XCTAssertFalse(busy(home + "/idle"))
        shell.terminate(); shell.waitUntilExit()
        XCTAssertFalse(busy(project))

        let tool = try run(program, in: "/")
        defer { tool.terminate(); tool.waitUntilExit() }
        XCTAssertTrue(busy(project + "/bin"))
    }

    func testProjectInUseBlocksItsBuildFolder() async throws {
        try write("app/node_modules/a")
        let artifact = home + "/app/node_modules"
        func finding(_ category: String) -> Finding {
            Finding(path: artifact, displayName: "", category: category, estimatedBytes: 1, risk: .review,
                    source: .deterministicRule, explanation: "", consequence: "", action: .moveToTrash)
                .matchingSnapshot(FileIdentity(path: artifact))
        }
        let source = home + "/app/index.js"
        let executor = ActionExecutor(auditLogger: AuditLogger(logFilePath: home + "/audit"))
        let snapshot = { ContextEnricher.OpenFilesSnapshot(openPaths: [(source, "node")]) }
        let blocked = await executor.execute(findings: [finding(ProjectArtifactsScanner.category)], dryRun: true, snapshot: snapshot)
        XCTAssertEqual(blocked.first?.succeeded, false)
        let other = await executor.execute(findings: [finding("test")], dryRun: true, snapshot: snapshot)
        XCTAssertEqual(other.first?.succeeded, true)
    }

    func testDeepEditKeepsAProjectActive() throws {
        try write("app/package.json", bytes: 2, age: 200)
        try write("app/node_modules/a", age: 200)
        for index in 0..<40 { try write("app/old\(index)", bytes: 1, age: 200) }
        let scanner = ProjectArtifactsScanner()
        let project = home + "/app"
        func days(limit: Int = 20_000) -> Int {
            Int(Date().timeIntervalSince(scanner.projectLastActivityDate(projectPath: project,
                fallback: .distantPast, limit: limit)) / 86_400)
        }
        XCTAssertEqual(days(), 200)
        XCTAssertEqual(days(limit: 5), 0)
        try write("app/src/a/b/c/view.js", bytes: 1, age: 3)
        XCTAssertEqual(days(), 3)
    }

    func testNewBuildFoldersNeedTheirProject() throws {
        try write("flutter/pubspec.yaml", bytes: 1)
        try write("flutter/build/app")
        try write("photos/build/house.jpg")
        try write("photos/build/site/package.json", bytes: 1)
        try write("photos/build/site/.svelte-kit/a")
        try write("android/build.gradle.kts", bytes: 1)
        try write("android/.gradle/a")
        let found = ProjectArtifactsScanner().scan(roots: [home, home + "/flutter"], minBytes: 1)
            .map { String($0.artifactPath.dropFirst(home.count + 1)) }
        XCTAssertEqual(found.sorted(), ["android/.gradle", "flutter/build", "photos/build/site/.svelte-kit"])
    }

    func testAppleModelsCountOnlyInstalledParts() throws {
        let type = "com.apple.MobileAsset.UAF.FM.Visual"
        let present = String(repeating: "a", count: 40), gone = String(repeating: "b", count: 40)
        for (id, name) in [(present, "one_1"), (present, "one_2"), (gone, "two_1")] {
            let archiver = NSKeyedArchiver(requiringSecureCoding: false)
            archiver.setClassName("MADAutoAssetDescriptor", for: AppleModels.Part.self)
            archiver.encode(AppleModels.Part(id: id, bytes: 5_000), forKey: NSKeyedArchiveRootObjectKey)
            let plist = ["SUCorePersistedStatePolicySecureCodedObjectsFields": ["assetDescriptor": archiver.encodedData]]
            let folder = home + "/persisted/AutoAssetDescriptors"
            try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
                .write(to: URL(fileURLWithPath: folder + "/AutoAssetDescriptors_Entry_\(type)_\(name)_0.state"))
        }
        XCTAssertNil(AppleModels.installedBytes(root: home))
        try fm.createDirectory(atPath: home + "/com_apple_MobileAsset_UAF_FM_Visual/purpose_auto/\(present).asset",
                               withIntermediateDirectories: true)
        XCTAssertEqual(AppleModels.installedBytes(root: home), 5_000)
    }
}
