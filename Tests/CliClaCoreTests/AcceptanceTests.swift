import XCTest
@testable import CliClaCore

final class AcceptanceTests: XCTestCase {
    func testMissingPathAndCancellation() {
        let scanner = DiskScanner()
        let token = ScanCancellationToken()
        let path = "/private/tmp/" + UUID().uuidString
        let stats = scanner.scanRoots([path], cancellationToken: token)
        XCTAssertEqual(stats.inaccessibleCount, 1)
        XCTAssertEqual(token.failureCount, 1)
        XCTAssertTrue(token.diagnostics.first?.contains(path) == true)
        token.cancel()
        XCTAssertNil(scanner.measurePath(path, token: token))
        XCTAssertEqual(token.failureCount, 1)
    }

    func testBrewPlanChangeEvenWithSameBytes() throws {
        let summary = "\nThis operation would free approximately 1.5MB of disk space."
        let a = try XCTUnwrap(BrewPreview("Would remove: a" + summary))
        let b = try XCTUnwrap(BrewPreview("Would remove: b" + summary))
        XCTAssertEqual(a.bytes, b.bytes)
        XCTAssertNotEqual(a.digest, b.digest)
    }

    func testOfflineProviderDoesNotProduceAdvice() async throws {
        let client = AIProviderClient { _ in throw URLError(.notConnectedToInternet) }
        let analyzer = AIAnalyzer(cacheStore: ScanCacheStore(databasePath: ":memory:"), client: client)
        do {
            try await analyzer.checkConnection(config: AIConfig(provider: .localEndpoint, isEnabled: true))
            XCTFail("No response was supplied")
        } catch { XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet) }
    }

    func testRestoreRejectsCollisionAndReplacement() throws {
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("a")
        let b = root.appendingPathComponent("b")
        try Data([1]).write(to: b)
        let receipt = try XCTUnwrap(TrashReceipt(original: a.path, trashed: b.path,
            expected: XCTUnwrap(FileIdentity(path: b.path)), parent: XCTUnwrap(FileIdentity(path: root.path))))
        try Data([2]).write(to: a)
        XCTAssertThrowsError(try receipt.restore())
        XCTAssertEqual(try Data(contentsOf: a), Data([2]))
        try fm.removeItem(at: a)
        try receipt.restore()
        XCTAssertEqual(try Data(contentsOf: a), Data([1]))
        try fm.removeItem(at: a)
        try Data([3,4]).write(to: b)
        XCTAssertThrowsError(try receipt.restore())
    }

    func testIsolatedAppLifecycle() async throws {
        guard let volume = ProcessInfo.processInfo.environment["CLICLA_TEST_VOLUME"] else {
            throw XCTSkip("Requires a disposable mounted disk image")
        }
        let fm = FileManager.default
        let base = URL(fileURLWithPath: volume)
        var a = stat(), b = stat()
        guard lstat(volume, &a) == 0, lstat(base.deletingLastPathComponent().path, &b) == 0,
              a.st_dev != b.st_dev, a.st_mode & S_IFMT == S_IFDIR else { throw CocoaError(.fileWriteNoPermission) }
        let root = base.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let bundle = root.appendingPathComponent("LabFixture.app/Contents")
        let cache = root.appendingPathComponent("Library/Caches/org.example.fixture")
        let peer = root.appendingPathComponent("Library/Caches/org.example.fixture2")
        for path in [bundle, cache, peer] { try fm.createDirectory(at: path, withIntermediateDirectories: true) }
        let info = ["CFBundleIdentifier": "org.example.fixture", "CFBundleName": "LabFixture",
                    "CFBundleExecutable": "LabFixture"]
        try PropertyListEncoder().encode(info).write(to: bundle.appendingPathComponent("Info.plist"))
        let data = Data(repeating: 71, count: 8 * 1024 * 1024)
        let file = cache.appendingPathComponent("sample")
        try data.write(to: file)
        func freeBytes() -> Int64 {
            var fs = statfs()
            guard statfs(volume, &fs) == 0 else { return -1 }
            return Int64(fs.f_bavail) * Int64(fs.f_bsize)
        }
        let tools = AppUninstaller(homeDirectory: root.path)
        let app = try XCTUnwrap(tools.discoverInstalledApps(appDirectories: [root.path]).first)
        XCTAssertEqual(app.relatedPaths.map(\.path), [cache.path])
        let executor = ActionExecutor(auditLogger: AuditLogger(logFilePath: root.appendingPathComponent("audit").path),
            ignoreStore: IgnoreListStore(filePath: root.appendingPathComponent("ignore").path))
        let plan = tools.buildUninstallFindings(for: app)
        let before = freeBytes()
        let results = await executor.execute(findings: plan, dryRun: false)
        let moved = freeBytes()
        XCTAssertEqual(results.count, 2)
        for result in results {
            XCTAssertTrue(result.succeeded, result.message)
            XCTAssertFalse(fm.fileExists(atPath: result.path))
            try XCTUnwrap(result.receipt).restore()
        }
        XCTAssertEqual(try Data(contentsOf: file), data)
        XCTAssertTrue(fm.fileExists(atPath: peer.path))
        XCTAssertEqual(tools.discoverInstalledApps(appDirectories: [root.path]).count, 1)
        let withFixture = freeBytes()
        let removed = executor.safeRecursiveUnlink(path: file.path)
        XCTAssertTrue(removed.0, removed.1 ?? "")
        try await Task.sleep(for: .seconds(2))
        print("APFS-LAB trashDelta=\(moved-before) unlinkDelta=\(freeBytes()-withFixture)")
    }
}

extension AcceptanceTests {
    func testLabeledProfilesAcrossBothModes() throws {
        let home = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: home) }
        let apps = ["Codex", "Claude", "Code", "Cursor", "Discord", "Slack", "Notion", "Obsidian", "Figma", "Antigravity"]
        var expected: [String: RiskLevel] = [:]
        var busy: [(String, String)] = []
        let blob = Data(repeating: 3, count: 300_000)
        for app in apps {
            for leaf in ["GPUCache", "Code Cache", "Cache", "DawnWebGPUCache", "DawnGraphiteCache", "Profile"] {
                let folder = home.appendingPathComponent("Library/Application Support/\(app)/\(leaf)")
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appendingPathComponent(leaf == "Cache" ? "session.sqlite" : "data")
                try blob.write(to: file)
                switch leaf {
                case "Profile": continue
                case "Cache": expected[folder.path] = .personal
                case "DawnWebGPUCache":
                    try fm.createDirectory(at: folder.appendingPathComponent(".git"), withIntermediateDirectories: false)
                    expected[folder.path] = .personal
                case "DawnGraphiteCache":
                    busy.append((file.path, app))
                    expected[folder.path] = .review
                default: expected[folder.path] = .safe
                }
            }
        }
        let engine = RulesEngine(rules: DefaultRules.builtInRules)
        for quick in [true, false] {
            let eval = engine.evaluate(scannedNodes: [], scanner: DiskScanner(), enricher: ContextEnricher(),
                openFiles: .init(openPaths: busy), appsGraph: InstalledAppsGraph(), home: home.path, cachesOnly: quick)
            let findings = SafetyGuard(homeDirectory: home.path).enforce(on: eval.findings)
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: findings.map { ($0.path, $0.risk) }), expected)
            XCTAssertEqual(findings.filter(\.isSelected).count, 20)
            XCTAssertTrue(findings.allSatisfy { !$0.isSelected || $0.risk == .safe })
        }
    }

    func testRejectContradictoryAI() {
        let analyzer = AIAnalyzer(cacheStore: ScanCacheStore(databasePath: ":memory:"))
        let response = #"[{"itemId":"gz_001","suggestedRisk":"C","recommendedAction":"trash","category":"Test","explanation":"Test","consequence":"Lost"}]"#
        XCTAssertThrowsError(try analyzer.parseVerdictsJSON(from: response))
    }
}
