import XCTest
import Foundation
import Darwin
import CryptoKit
@testable import CliClaCore

final class CliClaCoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CliClaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            // Ensure read-only test dirs can be removed
            let executor = ActionExecutor(safetyGuard: SafetyGuard(), auditLogger: AuditLogger(logFilePath: tempDir.appendingPathComponent("audit.jsonl").path))
            _ = executor.safeRecursiveUnlink(path: tempDir.path)
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testDiskScannerDeduplicatesHardlinksAndIgnoresSymlinks() throws {
        let dir = tempDir.appendingPathComponent("hardlink_test", isDirectory: true)
        let outsideDir = tempDir.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)

        let payload = Data(repeating: 0xAB, count: 128 * 1024) // 128 KB
        let fileA = dir.appendingPathComponent("a.bin")
        let fileB = dir.appendingPathComponent("b.bin")
        try payload.write(to: fileA)
        XCTAssertEqual(link(fileA.path, fileB.path), 0, "Hardlink creation should succeed")

        // Create an outside file + symlink inside `dir` pointing outside
        let outsideFile = outsideDir.appendingPathComponent("big.bin")
        try Data(repeating: 0xCD, count: 512 * 1024).write(to: outsideFile)
        let symlinkURL = dir.appendingPathComponent("link_to_outside")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: outsideDir)

        let scanner = DiskScanner()
        let measured = try XCTUnwrap(scanner.measurePath(dir.path))

        XCTAssertTrue(measured.hasHardlinksDeduplicated, "Should flag deduplicated hardlinks")
        XCTAssertEqual(measured.fileCount, 2)
        // Allocated size should be ~128 KB (counted once), NOT ~256 KB and NOT including 512 KB symlink target!
        XCTAssertGreaterThanOrEqual(measured.allocatedBytes, 128 * 1024)
        XCTAssertLessThan(measured.allocatedBytes, 200 * 1024)
    }

    func testPrivacySanitizerBlocksPersonalDirsAndRedactsPII() {
        let fakeHome = "/Users/alice"
        let sanitizer = PrivacySanitizer(homeDirectory: fakeHome)

        let nodes = [
            ScannedNode(path: "/Users/alice/Documents/SecretClient", name: "SecretClient", allocatedBytes: 200_000_000, fileCount: 10, directoryCount: 1, isDirectory: true, lastModified: Date()),
            ScannedNode(path: "/Users/alice/.ssh", name: ".ssh", allocatedBytes: 10_000, fileCount: 3, directoryCount: 0, isDirectory: true, lastModified: Date()),
            ScannedNode(path: "/Users/alice/Library/Application Support/Claude/vm_bundles", name: "vm_bundles", allocatedBytes: 11_000_000_000, fileCount: 5, directoryCount: 1, isDirectory: true, lastModified: Date(), topChildrenNames: ["alice@corp.com", "550e8400-e29b-41d4-a716-446655440000"]),
            ScannedNode(path: "/Users/alice/Work/ClientAlpha/node_modules", name: "node_modules", allocatedBytes: 600_000_000, fileCount: 1000, directoryCount: 50, isDirectory: true, lastModified: Date())
        ]

        let payload = sanitizer.buildPayload(nodes: nodes)
        XCTAssertEqual(payload.blockedPathsCount, 2, "Documents and .ssh must be blocked")
        XCTAssertEqual(payload.items.count, 2)
        XCTAssertFalse(payload.exactJSONString.contains("alice"), "Username must never appear in JSON")
        XCTAssertFalse(payload.exactJSONString.contains("SecretClient"), "Blocked personal dir must not appear")
        XCTAssertFalse(payload.exactJSONString.contains("ClientAlpha"), "Custom project name must be anonymized")
        XCTAssertFalse(payload.exactJSONString.contains("alice@corp.com"), "Email must be redacted")
        XCTAssertTrue(payload.exactJSONString.contains("<EMAIL>"))
        XCTAssertTrue(payload.exactJSONString.contains("<UUID>"))
        XCTAssertTrue(payload.exactJSONString.contains("<PROJECT_DIR>/node_modules"))
    }

    func testSafetyGuardEnforcesStopListLLMRiskCapAndGitDirty() throws {
        let guardEngine = SafetyGuard(homeDirectory: "/Users/alice")

        // 1. StopList exact & prefix
        XCTAssertFalse(guardEngine.isPathSafeToMutate("/").safe)
        XCTAssertFalse(guardEngine.isPathSafeToMutate("/System/Library").safe)
        XCTAssertFalse(guardEngine.isPathSafeToMutate("/Users/alice/.ssh/id_ed25519").safe)
        XCTAssertFalse(guardEngine.isPathSafeToMutate("/Users/alice/Library/Keychains/login.keychain-db").safe)

        // 2. Symlink escape pointing to /System
        let evilLink = tempDir.appendingPathComponent("evil_cache_link")
        try FileManager.default.createSymbolicLink(atPath: evilLink.path, withDestinationPath: "/System")
        XCTAssertFalse(guardEngine.isPathSafeToMutate(evilLink.path).safe, "Symlink pointing to /System must be blocked")

        // 3. LLM Risk Cap: AI-estimated Risk A must be downgraded to Risk B & deselected
        let aiFinding = Finding(
            path: tempDir.appendingPathComponent("some_cache").path,
            displayName: "Some Cache",
            category: "AI",
            estimatedBytes: 100_000_000,
            risk: .safe,
            source: .aiEstimate,
            explanation: "AI thinks it's safe",
            consequence: "Re-downloads",
            action: .moveToTrash,
            isSelected: true
        )
        let enforcedAI = guardEngine.enforce(on: aiFinding)
        XCTAssertEqual(enforcedAI.risk, .review)
        XCTAssertFalse(enforcedAI.isSelected)

        // 4. Dirty git repo must be forced to Risk C (personal)
        let dirtyGitFinding = Finding(
            path: tempDir.appendingPathComponent("my_repo").path,
            displayName: "My Repo",
            category: "Dev",
            estimatedBytes: 500_000_000,
            risk: .safe,
            source: .deterministicRule,
            explanation: "Test",
            consequence: "Test",
            action: .moveToTrash,
            context: EnrichmentContext(hasGitRepo: true, isGitDirty: true),
            isSelected: true
        )
        let enforcedGit = guardEngine.enforce(on: dirtyGitFinding)
        XCTAssertEqual(enforcedGit.risk, .personal)
        XCTAssertFalse(enforcedGit.isSelected)

        // 5. Open FD downgrades Risk A to Risk B
        let openFDFinding = Finding(
            path: tempDir.appendingPathComponent("active_cache").path,
            displayName: "Active Cache",
            category: "Cache",
            estimatedBytes: 100_000_000,
            risk: .safe,
            source: .deterministicRule,
            explanation: "Test",
            consequence: "Test",
            action: .directUnlink,
            context: EnrichmentContext(openByProcesses: ["Xcode"]),
            isSelected: true
        )
        let enforcedFD = guardEngine.enforce(on: openFDFinding)
        XCTAssertEqual(enforcedFD.risk, .review)
        XCTAssertFalse(enforcedFD.isSelected)
    }

    func testActionExecutorDryRunAndReadOnlyUnlinkWithoutFollowingSymlinks() async throws {
        let auditPath = tempDir.appendingPathComponent("audit.jsonl").path
        let logger = AuditLogger(logFilePath: auditPath)
        let executor = ActionExecutor(safetyGuard: SafetyGuard(), auditLogger: logger)

        // Create a read-only Go-cache-like directory containing a symlink to a protected target outside
        let targetDir = tempDir.appendingPathComponent("ro_gomod_cache", isDirectory: true)
        let nestedDir = targetDir.appendingPathComponent("mod/pkg", isDirectory: true)
        let outsideProtected = tempDir.appendingPathComponent("important_outside", isDirectory: true)
        let outsideFile = outsideProtected.appendingPathComponent("keep_me.txt")

        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideProtected, withIntermediateDirectories: true)
        try Data("precious".utf8).write(to: outsideFile)

        let roFile = nestedDir.appendingPathComponent("go.mod")
        try Data("module example".utf8).write(to: roFile)
        try FileManager.default.createSymbolicLink(
            at: nestedDir.appendingPathComponent("escape_link"),
            withDestinationURL: outsideProtected
        )

        // Make file and directory read-only like Go module cache
        chmod(roFile.path, 0o444)
        chmod(nestedDir.path, 0o555)

        let finding = Finding(
            path: targetDir.path,
            displayName: "Go Mod Cache",
            category: "Dev",
            estimatedBytes: 4096,
            risk: .safe,
            source: .deterministicRule,
            explanation: "Test",
            consequence: "Test",
            action: .directUnlink,
            isSelected: true
        )

        // 1. Dry-run must NOT delete anything
        let dryResults = await executor.execute(findings: [finding], dryRun: true)
        XCTAssertEqual(dryResults.count, 1)
        XCTAssertTrue(dryResults[0].succeeded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: targetDir.path))

        // 2. Real DirectUnlink must delete read-only cache AND leave outside symlink target untouched!
        let realResults = await executor.execute(findings: [finding], dryRun: false)
        XCTAssertEqual(realResults.count, 1)
        XCTAssertTrue(realResults[0].succeeded, realResults[0].message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideFile.path), "Symlink target outside deleted dir MUST survive!")

        // 3. Audit log must record both entries
        let history = await logger.readHistory()
        XCTAssertEqual(history.count, 2)
    }

    func testDiskMonitorDiffSnapshotsFindsTopGrowers() {
        let prev: [String: Int64] = [
            "/Users/alice/Library/Caches/Xcode": 500_000_000,
            "/Users/alice/.cache/stable": 200_000_000
        ]
        let current = [
            ScannedNode(path: "/Users/alice/Library/Caches/Xcode", name: "Xcode", allocatedBytes: 2_500_000_000, fileCount: 100, directoryCount: 10, isDirectory: true, lastModified: Date()),
            ScannedNode(path: "/Users/alice/.cache/stable", name: "stable", allocatedBytes: 205_000_000, fileCount: 10, directoryCount: 1, isDirectory: true, lastModified: Date()),
            ScannedNode(path: "/Users/alice/Library/Caches/NewBig", name: "NewBig", allocatedBytes: 900_000_000, fileCount: 50, directoryCount: 2, isDirectory: true, lastModified: Date())
        ]

        let deltas = DiskMonitor.diffSnapshots(previous: prev, current: current, minGrowthBytes: 50_000_000)
        XCTAssertEqual(deltas.count, 2)
        XCTAssertEqual(deltas[0].name, "Xcode")
        XCTAssertEqual(deltas[0].deltaBytes, 2_000_000_000)
        XCTAssertEqual(deltas[1].name, "NewBig")
        XCTAssertEqual(deltas[1].deltaBytes, 900_000_000)
    }

    func testAppUninstallerMatchesBundleIdAndLaunchAgentsWithoutFalsePositives() throws {
        let fakeHome = tempDir.appendingPathComponent("fake_home", isDirectory: true)
        let fm = FileManager.default
        let appSupport = fakeHome.appendingPathComponent("Library/Application Support", isDirectory: true)
        let caches = fakeHome.appendingPathComponent("Library/Caches", isDirectory: true)
        let launchAgents = fakeHome.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        try fm.createDirectory(at: appSupport, withIntermediateDirectories: true)
        try fm.createDirectory(at: caches, withIntermediateDirectories: true)
        try fm.createDirectory(at: launchAgents, withIntermediateDirectories: true)

        // Matching artifacts for com.acme.widgetapp ("WidgetApp")
        let matchSupport = appSupport.appendingPathComponent("WidgetApp", isDirectory: true)
        let matchCache = caches.appendingPathComponent("com.acme.widgetapp", isDirectory: true)
        let unrelatedDir = appSupport.appendingPathComponent("OtherApp", isDirectory: true)
        try fm.createDirectory(at: matchSupport, withIntermediateDirectories: true)
        try fm.createDirectory(at: matchCache, withIntermediateDirectories: true)
        try fm.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 8192).write(to: matchSupport.appendingPathComponent("data.bin"))

        let plistURL = launchAgents.appendingPathComponent("com.acme.widgetapp.helper.plist")
        let plistDict: NSDictionary = ["Label": "com.acme.widgetapp.helper", "Program": "/Applications/WidgetApp.app/Contents/MacOS/WidgetApp"]
        plistDict.write(to: plistURL, atomically: true)

        let uninstaller = AppUninstaller(homeDirectory: fakeHome.path)
        let artifacts = uninstaller.findRelatedArtifacts(
            bundleId: "com.acme.widgetapp",
            appName: "WidgetApp",
            execName: "WidgetApp"
        )

        let paths = Set(artifacts.map(\.path))
        XCTAssertTrue(paths.contains(matchSupport.path))
        XCTAssertTrue(paths.contains(matchCache.path))
        XCTAssertTrue(paths.contains(plistURL.path))
        XCTAssertFalse(paths.contains(unrelatedDir.path), "Unrelated folder must never be matched")
        XCTAssertEqual(artifacts.first(where: { $0.path == plistURL.path })?.launchdLabel, "com.acme.widgetapp.helper")
    }

    func testLaunchAgentsManagerDetectsBrokenVsValidAgents() throws {
        let fakeHome = tempDir.appendingPathComponent("agents_home", isDirectory: true)
        let agentsDir = fakeHome.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: agentsDir, withIntermediateDirectories: true)

        let brokenPlist: NSDictionary = [
            "Label": "com.deleted.ghost",
            "Program": "/Applications/GhostApp.app/Contents/MacOS/GhostApp",
            "RunAtLoad": true
        ]
        brokenPlist.write(to: agentsDir.appendingPathComponent("com.deleted.ghost.plist"), atomically: true)

        let validPlist: NSDictionary = [
            "Label": "com.valid.echo",
            "ProgramArguments": ["/bin/echo", "ok"],
            "KeepAlive": false
        ]
        validPlist.write(to: agentsDir.appendingPathComponent("com.valid.echo.plist"), atomically: true)

        let mgr = LaunchAgentsManager(homeDirectory: fakeHome.path)
        let agents = mgr.listUserAgents()

        XCTAssertEqual(agents.count, 2)
        // Broken agent sorted first
        XCTAssertEqual(agents[0].label, "com.deleted.ghost")
        XCTAssertFalse(agents[0].programExists)
        XCTAssertEqual(mgr.buildRemovalFinding(for: agents[0]).risk, .safe)

        XCTAssertEqual(agents[1].label, "com.valid.echo")
        XCTAssertTrue(agents[1].programExists)
        XCTAssertEqual(mgr.buildRemovalFinding(for: agents[1]).risk, .review)
    }

    func testVersionFileMatchesCodeAndSemVerComparison() throws {
        // Locate repo VERSION file relative to test file
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CliClaCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
        let versionPath = repoRoot.appendingPathComponent("VERSION")
        let versionOnDisk = try String(contentsOf: versionPath, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        XCTAssertEqual(versionOnDisk, CliClaVersion.current, "VERSION file must match CliClaVersion.current")
        XCTAssertLessThan(CliClaVersion.compareSemVer("1.3.0", "1.4.0"), 0)
        XCTAssertGreaterThan(CliClaVersion.compareSemVer("v1.4.0", "1.4.0-rc.1"), 0)
        XCTAssertEqual(CliClaVersion.compareSemVer("v1.4.0", "1.4.0"), 0)
    }

    func testGitHubUpdaterRestartRequiredAndCryptoVerification() async throws {
        let priv = Curve25519.Signing.PrivateKey()
        let pubB64 = priv.publicKey.rawRepresentation.base64EncodedString()
        let updater = GitHubReleaseUpdater(trustedPublicKeysBase64: [pubB64])

        // 1. On-disk version newer than running process MUST yield restartRequired
        let status = await updater.checkLatestRelease(
            repoSlug: "example/clicla",
            runningVersion: "1.3.0",
            installedVersion: "1.4.0"
        )
        XCTAssertEqual(status, .restartRequired(running: "1.3.0", installed: "1.4.0"))

        // 2. SHA-256 and Ed25519 signature verification
        let payload = Data("clicla-release-archive".utf8)
        let sha = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        XCTAssertTrue(updater.verifySHA256(data: payload, expectedHex: "\(sha)  CliCla.zip\n"))
        XCTAssertFalse(updater.verifySHA256(data: payload, expectedHex: "deadbeef"))

        let sig = try priv.signature(for: payload)
        XCTAssertTrue(updater.verifyEd25519(data: payload, signatureData: sig))
        XCTAssertFalse(updater.verifyEd25519(data: Data("tampered".utf8), signatureData: sig))
    }

    func testLargeFilesScannerFindsBigFilesAndSkipsAppBundlesAndSymlinks() throws {
        let root = tempDir.appendingPathComponent("large_root", isDirectory: true)
        let appBundle = root.appendingPathComponent("Fake.app/Contents/MacOS", isDirectory: true)
        let outside = tempDir.appendingPathComponent("outside_large", isDirectory: true)
        try FileManager.default.createDirectory(at: appBundle, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        let bigVideo = root.appendingPathComponent("demo.mp4")
        let bigArchive = root.appendingPathComponent("backup.zip")
        let smallDoc = root.appendingPathComponent("tiny.txt")
        let bundledBin = appBundle.appendingPathComponent("FakeApp")
        let outsideFile = outside.appendingPathComponent("secret.mkv")

        let twoHundredKB = Data(repeating: 0x42, count: 200 * 1024)
        try twoHundredKB.write(to: bigVideo)
        try Data(repeating: 0x11, count: 150 * 1024).write(to: bigArchive)
        try Data("small".utf8).write(to: smallDoc)
        try twoHundredKB.write(to: bundledBin)
        try twoHundredKB.write(to: outsideFile)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("link_out"),
            withDestinationURL: outside
        )

        let scanner = LargeFilesScanner()
        let found = scanner.scan(roots: [root.path], minBytes: 100 * 1024)
        let names = Set(found.map(\.name))

        XCTAssertTrue(names.contains("demo.mp4"))
        XCTAssertTrue(names.contains("backup.zip"))
        XCTAssertFalse(names.contains("tiny.txt"))
        XCTAssertFalse(names.contains("FakeApp"), "Files inside .app bundles must be skipped")
        XCTAssertFalse(names.contains("secret.mkv"), "Symlinks must never be followed")
        XCTAssertEqual(found.first(where: { $0.name == "demo.mp4" })?.category, .video)
        XCTAssertEqual(found.first(where: { $0.name == "backup.zip" })?.category, .archive)
    }

    func testProjectArtifactsScannerDetectsNodeAndRustArtifactsWithMarkerValidation() throws {
        let workspace = tempDir.appendingPathComponent("dev_projects", isDirectory: true)
        let jsProject = workspace.appendingPathComponent("web-app", isDirectory: true)
        let jsNodeModules = jsProject.appendingPathComponent("node_modules", isDirectory: true)
        let fakeTargetDir = workspace.appendingPathComponent("not-rust/target", isDirectory: true)

        try FileManager.default.createDirectory(at: jsNodeModules, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fakeTargetDir, withIntermediateDirectories: true)
        try Data("{\"name\":\"web-app\"}".utf8).write(to: jsProject.appendingPathComponent("package.json"))
        try Data(repeating: 0x55, count: 128 * 1024).write(to: jsNodeModules.appendingPathComponent("bundle.js"))
        try Data(repeating: 0x66, count: 128 * 1024).write(to: fakeTargetDir.appendingPathComponent("artifact.bin"))

        let scanner = ProjectArtifactsScanner()
        let found = scanner.scan(roots: [workspace.path], minBytes: 64 * 1024)

        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].projectName, "web-app")
        XCTAssertEqual(found[0].artifactName, "node_modules")
        XCTAssertEqual(found[0].ecosystem, "Node.js")

        let finding = scanner.buildRemovalFinding(for: found[0])
        XCTAssertEqual(finding.action, .moveToTrash)
        XCTAssertFalse(finding.isSelected)
    }

    func testDuplicatesScannerFindsExactCopiesAndSuggestsKeep() throws {
        let root = tempDir.appendingPathComponent("dupes_root", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let payload = Data(repeating: 0x7A, count: 16 * 1024)
        let copy1 = root.appendingPathComponent("original.bin")
        let copy2 = root.appendingPathComponent("copy_of_original.bin")
        let unique = root.appendingPathComponent("unique.bin")

        try payload.write(to: copy1)
        try payload.write(to: copy2)
        try Data(repeating: 0x2B, count: 16 * 1024).write(to: unique)

        let scanner = DuplicatesScanner()
        let groups = scanner.scan(roots: [root.path], minBytes: 4 * 1024)

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].files.count, 2)
        XCTAssertEqual(groups[0].files.filter(\.isSuggestedKeep).count, 1)
        XCTAssertEqual(groups[0].reclaimableBytes, Int64(payload.count))
    }

    func testLocalAIModelsScannerDetectsOllamaAndHuggingFaceModels() throws {
        let fakeHome = tempDir.appendingPathComponent("ai_home", isDirectory: true)
        let ollamaManifestDir = fakeHome.appendingPathComponent(".ollama/models/manifests/registry.ollama.ai/library/llama3.2", isDirectory: true)
        let hfModelDir = fakeHome.appendingPathComponent(".cache/huggingface/hub/models--Qwen--Qwen2.5-7B", isDirectory: true)
        try FileManager.default.createDirectory(at: ollamaManifestDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hfModelDir, withIntermediateDirectories: true)

        let manifestJSON = #"{"layers":[{"size":2000000000},{"size":150000000}]}"#
        try Data(manifestJSON.utf8).write(to: ollamaManifestDir.appendingPathComponent("latest"))
        try Data(repeating: 0x33, count: 12 * 1024 * 1024).write(to: hfModelDir.appendingPathComponent("weights.bin"))

        let scanner = LocalAIModelsScanner()
        let models = scanner.scan(homeDirectory: fakeHome.path)

        XCTAssertEqual(models.count, 2)
        let ollama = try XCTUnwrap(models.first(where: { $0.runtime == .ollama }))
        XCTAssertEqual(ollama.name, "llama3.2:latest")
        XCTAssertEqual(ollama.allocatedBytes, 2_150_000_000)

        let hf = try XCTUnwrap(models.first(where: { $0.runtime == .huggingFace }))
        XCTAssertEqual(hf.name, "Qwen/Qwen2.5-7B")
    }

    func testSpaceLensScannerMeasuresChildrenAndShares() throws {
        let root = tempDir.appendingPathComponent("lens_root", isDirectory: true)
        let bigDir = root.appendingPathComponent("big_folder", isDirectory: true)
        let smallDir = root.appendingPathComponent("small_folder", isDirectory: true)
        try FileManager.default.createDirectory(at: bigDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: smallDir, withIntermediateDirectories: true)

        try Data(repeating: 0x01, count: 400 * 1024).write(to: bigDir.appendingPathComponent("a.bin"))
        try Data(repeating: 0x02, count: 100 * 1024).write(to: smallDir.appendingPathComponent("b.bin"))

        let lens = SpaceLensScanner()
        let entries = lens.inspectDirectory(path: root.path, minBytes: 50 * 1024)

        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].name, "big_folder")
        XCTAssertGreaterThan(entries[0].shareOfParent, 0.7)
    }

    func testIgnoreListStorePersistsAndMatchesSubpaths() {
        let storePath = tempDir.appendingPathComponent("ignore.json").path
        let store = IgnoreListStore(filePath: storePath)
        XCTAssertTrue(store.loadPaths().isEmpty)

        let ignoredDir = tempDir.appendingPathComponent("KeepMe").path
        let added = store.add(path: ignoredDir)
        XCTAssertEqual(added.count, 1)
        XCTAssertTrue(store.isIgnored(ignoredDir))
        XCTAssertTrue(store.isIgnored("\(ignoredDir)/sub/file.bin"))
        XCTAssertFalse(store.isIgnored(tempDir.appendingPathComponent("Other").path))

        let afterRemove = store.remove(path: ignoredDir)
        XCTAssertTrue(afterRemove.isEmpty)
    }

    func testVMImagesScannerDetectsUTMAndParallelsBundles() throws {
        let fakeHome = tempDir.appendingPathComponent("vm_home", isDirectory: true)
        let parallelsBundle = fakeHome.appendingPathComponent("Parallels/Ubuntu.pvm", isDirectory: true)
        try FileManager.default.createDirectory(at: parallelsBundle, withIntermediateDirectories: true)
        try Data(repeating: 0xAA, count: 52 * 1024 * 1024).write(to: parallelsBundle.appendingPathComponent("disk.hdd"))

        let scanner = VMImagesScanner()
        let vms = scanner.scan(homeDirectory: fakeHome.path)
        XCTAssertEqual(vms.count, 1)
        XCTAssertEqual(vms[0].hypervisor, .parallels)
        XCTAssertEqual(vms[0].name, "Ubuntu.pvm")
        XCTAssertFalse(vms[0].isRunning)
    }

    func testAPFSExtentAnalyzerDeduplicatesIdenticalCloneExtents() throws {
        let src = tempDir.appendingPathComponent("clone_src.bin")
        let dst = tempDir.appendingPathComponent("clone_dst.bin")
        try Data(repeating: 0xEE, count: 256 * 1024).write(to: src)

        let cp = ShellRunner.run(executable: "/bin/cp", arguments: ["-c", src.path, dst.path], timeoutSeconds: 5)
        guard cp.exitCode == 0 else {
            // Skip clone-specific assertion on non-APFS volumes
            return
        }

        let analyzer = APFSExtentAnalyzer()
        let analysis = analyzer.analyzeFiles([src.path, dst.path])
        XCTAssertEqual(analysis.inspectedFiles, 2)
        XCTAssertGreaterThan(analysis.totalLogicalAllocatedBytes, 0)
        XCTAssertLessThanOrEqual(analysis.uniquePhysicalBytes, analysis.totalLogicalAllocatedBytes)
    }
}
