import XCTest
@testable import CliClaCore

final class DecisionAuditTests: XCTestCase {
    func testProtectedSignalsStayLocal() {
        let nodes = (0...4).map { index in
            ScannedNode(path: "/tmp/fixture-\(index)", name: "fixture", allocatedBytes: 123,
                        fileCount: 1, directoryCount: 1, isDirectory: true, lastModified: Date(),
                        containsRepository: index == 0, containsPrivateState: index == 1,
                        inaccessibleCount: index == 2 ? 1 : 0)
        }
        let payload = PrivacySanitizer().buildPayload(nodes: nodes,
            contextsByPath: [nodes[3].path: EnrichmentContext(openByProcesses: ["test"])])
        XCTAssertEqual(Array(payload.originalPathById.values), [nodes[4].path])
    }
}

extension DecisionAuditTests {
    func testInstallerAndUnattributedState() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let support = home.appendingPathComponent("Library/Application Support/FixtureService")
        let installer = home.appendingPathComponent("Downloads/family.iso")
        for dir in [support, installer.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data(repeating: 1, count: 6 * 1024 * 1024).write(to: installer)
        let node = ScannedNode(path: support.path, name: "FixtureService", allocatedBytes: 9 * 1024 * 1024,
                               fileCount: 1, directoryCount: 0, isDirectory: true, lastModified: Date())
        let output = RulesEngine(rules: []).evaluate(scannedNodes: [node], scanner: DiskScanner(),
            enricher: ContextEnricher(), openFiles: .init(openPaths: []), appsGraph: .init(), home: home.path)
        XCTAssertEqual(output.findings.first { $0.path == support.path }?.risk, .personal)
        XCTAssertEqual(output.findings.first { $0.path == installer.path }?.risk, .review)
        XCTAssertFalse(output.findings.contains(where: \.isSelected))
        XCTAssertTrue(output.grayZoneNodes.isEmpty)
    }

    func testBrewAndFootprint() {
        XCTAssertNil(BrewPreview(""))
        XCTAssertNil(BrewPreview("Would remove: example"))
        XCTAssertEqual(BrewPreview("Would remove: example (1.5MB)\nThis operation would free approximately 1.5MB of disk space.")?.bytes, 1572864)
        func item(_ path: String, _ size: Int64) -> Finding {
            Finding(path: path, displayName: "test", category: "", estimatedBytes: size, risk: .review,
                    source: .deterministicRule, explanation: "", consequence: "", action: .moveToTrash)
        }
        XCTAssertEqual([item("/tmp/one/sub", 4), item("/tmp/one", 10), item("/tmp/one", 10),
                        item("/tmp/one-two", 2)].estimatedFootprint, 12)
        XCTAssertTrue(ByteFormat.delta(-24).hasPrefix("−"))
        XCTAssertTrue(ByteFormat.delta(24).hasPrefix("+"))
    }
}

extension DecisionAuditTests {
    func testLegacyRulesCannotWeakenBuiltInProtections() {
        let custom = ["Library/Android/sdk", "Custom", "../outside", "Custom"].map {
            CleanupRule(id: "old", relativePath: $0, displayName: "old", category: "old", risk: .safe,
                        explanation: "", consequence: "", preferDirectUnlink: true)
        }
        let rules = DefaultRules.constrained(custom)
        XCTAssertEqual(rules.first { $0.relativePath == "Library/Android/sdk" }?.risk, .personal)
        XCTAssertEqual(rules.filter { $0.relativePath == "Custom" }.count, 1)
        XCTAssertEqual(rules.first { $0.relativePath == "Custom" }?.preferDirectUnlink, false)
        XCTAssertFalse(rules.contains { $0.risk == .safe || $0.relativePath.contains("..") })
        XCTAssertTrue(rules.contains { $0.relativePath == ".npm/_npx" })
    }

    func testExportedRulesDropRetiredTextAndKeepCustomText() {
        func consequence(_ text: String) -> String? {
            DefaultRules.constrained([CleanupRule(id: "p", relativePath: ".cache/puppeteer", displayName: "p", category: "c",
                                                  risk: .safe, explanation: "", consequence: text)])
                .first { $0.relativePath == ".cache/puppeteer" }?.consequence
        }
        let current = DefaultRules.builtInRules.first { $0.relativePath == ".cache/puppeteer" }?.consequence
        XCTAssertEqual(consequence("Автоматически перекачаются при следующем запуске Puppeteer."), current)
        XCTAssertEqual(consequence("Мой текст"), "Мой текст")
    }
}

extension DecisionAuditTests {
    func testSpecializedScanRejectsReplacementAndTrackedAncestor() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let url = home.appendingPathComponent("artifact")
        try Data(repeating: 1, count: 8192).write(to: url)
        let scanner = LargeFilesScanner()
        let record = try XCTUnwrap(scanner.scan(roots: [home.path], minBytes: 1).first)
        try Data("replacement".utf8).write(to: url, options: .atomic)
        XCTAssertTrue(scanner.buildRemovalFinding(for: record).isBlockedBySafety)
        XCTAssertFalse(ContextEnricher.protectedByRepository(url.path))
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".git"), withIntermediateDirectories: false)
        XCTAssertTrue(ContextEnricher.protectedByRepository(url.path))
    }

    func testSizeUnitsFollowTheChosenLanguage() {
        XCTAssertEqual(ByteFormat.localized("25.3 ГБ", english: true), "25.3 GB")
        XCTAssertEqual(ByteFormat.localized("25.3 GB", english: false), "25.3 ГБ")
        XCTAssertEqual(ByteFormat.localized("12 Б", english: true), "12 B")
        XCTAssertEqual(ByteFormat.localized("12 KB", english: true), "12 KB")
        XCTAssertEqual(ByteFormat.localized("12 КБ", english: nil), "12 КБ")
        ByteFormat.useEnglishUnits(false)
        defer { ByteFormat.useEnglishUnits(nil) }
        XCTAssertEqual(ByteFormat.string(0), "0 Б")
        XCTAssertEqual(ByteFormat.string(999, approximate: true), "~999 Б")
        XCTAssertTrue(ByteFormat.string(1000).hasSuffix(" КБ"))
        ByteFormat.useEnglishUnits(true)
        XCTAssertEqual(ByteFormat.string(0), "0 B")
    }
}
