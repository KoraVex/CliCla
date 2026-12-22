import XCTest
@testable import CliClaCore

final class CacheCatalogTests: XCTestCase {
    let path = "Library/Caches/Codex/Default/Code Cache"

    func testLegacyCatalogKeepsNewCacheManual() {
        let rules = DefaultRules.constrained([])
        XCTAssertEqual(rules.first { $0.relativePath == path }?.risk, .review)
        XCTAssertEqual(rules.first { $0.relativePath == "Library/Caches/com.anthropic.claudefordesktop.ShipIt" }?.risk, .personal)
        XCTAssertFalse(rules.contains { $0.relativePath == "Library/Caches/Codex/Default" })
        XCTAssertEqual(DefaultRules.builtInRules.first { $0.relativePath == path }?.risk, .safe)
    }
}

extension CacheCatalogTests {
    func testFocusedScanRespectsExplicitProtection() throws {
        let custom = CleanupRule(id: "mine", relativePath: path, displayName: "custom", category: "mine",
                                 risk: .personal, explanation: "", consequence: "")
        let rules = DefaultRules.constrained([custom], cacheScan: true)
        XCTAssertEqual(rules.filter { $0.relativePath == path }.map(\.risk), [.personal])
        XCTAssertEqual(rules.first { $0.relativePath == "Library/Caches/node-gyp" }?.risk, .safe)
        XCTAssertEqual(Set(DefaultRules.builtInRules.map(\.relativePath)).count, DefaultRules.builtInRules.count)
    }

    func testCacheIsolationAndMutation() async throws {
        let fm = FileManager.default
        let home = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        let leaf = home.appendingPathComponent(path)
        try fm.createDirectory(at: leaf, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        let blob = leaf.appendingPathComponent("script")
        try Data(repeating: 3, count: 800_000).write(to: blob)
        let engine = RulesEngine(rules: DefaultRules.builtInRules)
        func scan(_ open: String) -> [Finding] {
            let result = engine.evaluate(scannedNodes: [], scanner: DiskScanner(), enricher: ContextEnricher(),
                openFiles: .init(openPaths: [(open, "test")]), appsGraph: InstalledAppsGraph(),
                home: home.path, cachesOnly: true)
            return SafetyGuard(homeDirectory: home.path).enforce(on: result.findings)
        }
        XCTAssertTrue(CacheCatalog.isDirectory(leaf.path))
        XCTAssertGreaterThan(DiskScanner().measurePath(leaf.path)?.allocatedBytes ?? 0, 262144)
        let safe = try XCTUnwrap(scan("/unrelated").first)
        XCTAssertTrue(safe.isSelected)
        XCTAssertEqual(safe.action, .moveToTrash)
        let busy = try XCTUnwrap(scan(blob.path).first)
        XCTAssertEqual(busy.risk, .review)
        XCTAssertFalse(busy.isSelected)
        let secret = leaf.appendingPathComponent("session.sqlite")
        try Data([1]).write(to: secret)
        XCTAssertEqual(scan("/unrelated").first?.risk, .personal)
        let executor = ActionExecutor(auditLogger: AuditLogger(logFilePath: home.appendingPathComponent("log").path),
                                      ignoreStore: IgnoreListStore(filePath: home.appendingPathComponent("ignore").path))
        let attempt = await executor.execute(findings: [safe], dryRun: true) { .init(openPaths: [("/other", "test")]) }
        XCTAssertEqual(attempt.first?.succeeded, false)
        XCTAssertTrue(fm.fileExists(atPath: secret.path))
        let profile = leaf.deletingLastPathComponent()
        let moved = home.appendingPathComponent("moved")
        try fm.moveItem(at: profile, to: moved)
        try fm.createSymbolicLink(at: profile, withDestinationURL: moved)
        XCTAssertTrue(scan("/unrelated").isEmpty)
    }
}

extension CacheCatalogTests {
    func testProtectedMediaAndOfflinePackages() throws {
        let home = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: home) }
        let targets = ["Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/appstore/account-123/postbox/media",
                       "Library/Application Support/AnkiProgramFiles/Cache", "Library/Caches/com.google.antigravity",
                       "Library/Caches/com.anthropic.claudefordesktop.ShipIt", "Library/Caches/org.example.app/WebKit/NetworkCache"]
        for path in targets {
            let item = home.appendingPathComponent(path)
            try fm.createDirectory(at: item, withIntermediateDirectories: true)
            try Data(repeating: 3, count: 1_200_000).write(to: item.appendingPathComponent("payload"))
        }
        let engine = RulesEngine(rules: DefaultRules.builtInRules)
        for quick in [true, false] {
            let eval = engine.evaluate(scannedNodes: [], scanner: DiskScanner(), enricher: ContextEnricher(),
                openFiles: .init(openPaths: [("/other", "test")]), appsGraph: InstalledAppsGraph(),
                home: home.path, cachesOnly: quick)
            XCTAssertEqual(eval.findings.count, 5)
            XCTAssertEqual(eval.findings.filter { $0.risk == .personal }.count, 3)
            XCTAssertFalse(eval.findings.contains { $0.isSelected })
        }
    }
}
