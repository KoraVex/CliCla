import XCTest
@testable import CliClaCore

final class ExpandedCatalogTests: XCTestCase {
    let fm = FileManager.default
    let base = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
    override func setUpWithError() throws { try fm.createDirectory(at: base, withIntermediateDirectories: false) }
    override func tearDownWithError() throws { try fm.removeItem(at: base) }

    func testCacheDiscoveryKeepsProfilesAndDatabases() throws {
        let target = "Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari"
        for leaf in ["WebKitCache", "TabSnapshots", "History", "PageContext"] {
            let item = base.appendingPathComponent(target + "/" + leaf)
            try fm.createDirectory(at: item, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 1_300_000).write(to: item.appendingPathComponent("private.sqlite"))
        }
        let engine = RulesEngine(rules: DefaultRules.builtInRules)
        let items = engine.evaluate(scannedNodes: [], scanner: DiskScanner(), enricher: ContextEnricher(),
            openFiles: .init(openPaths: [("/other","test")]), appsGraph: InstalledAppsGraph(),
            home: base.path, cachesOnly: true).findings
        XCTAssertEqual(items.map(\.path), [base.path + "/" + target + "/WebKitCache"])
        XCTAssertEqual(items.first?.risk, .personal)
        XCTAssertFalse(items.contains { $0.isSelected })
    }

    func testUninstallerUsesRealNameAndProtectsApple() throws {
        for name in ["Editor", "AppleFixture"] {
            let folder = base.appendingPathComponent(name + ".app/Contents")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let plist = ["CFBundleIdentifier": name == "Editor" ? "example.editor" : "com.apple.fixture",
                         "CFBundleDisplayName": "  "]
            try PropertyListEncoder().encode(plist).write(to: folder.appendingPathComponent("Info.plist"))
        }
        let tool = AppUninstaller(homeDirectory: base.path)
        let apps = tool.discoverInstalledApps(appDirectories: [base.path])
        XCTAssertEqual(Set(apps.map(\.name)), ["Editor","AppleFixture"])
        let apple = try XCTUnwrap(apps.first { $0.name == "AppleFixture" })
        XCTAssertTrue(tool.buildUninstallFindings(for: apple).isEmpty)
    }
}

extension ExpandedCatalogTests {
    func testScheduleExactOwners() {
        let root = base.path + "/Library/Application Support/"
        XCTAssertNotNil(ScheduledCachePolicy.owner(root + "Claude/GPUCache", home: base.path))
        XCTAssertNotNil(ScheduledCachePolicy.owner(root + "Claude/Code Cache", home: base.path))
        for path in ["Claude/Cache", "Unknown/GPUCache", "Claude/GPUCache/../GPUCache", "Claude/GPUCache/index"] {
            XCTAssertNil(ScheduledCachePolicy.owner(root + path, home: base.path))
        }
    }

    func testStaleRequiresOnlyOldRegularCacheFiles() throws {
        let index = base.appendingPathComponent("index")
        try Data([1]).write(to: index)
        let future = Date().addingTimeInterval(8 * 86400)
        XCTAssertFalse(ScheduledCachePolicy.stale(base.path, now: Date()))
        XCTAssertTrue(ScheduledCachePolicy.stale(base.path, now: future))
        let unknown = base.appendingPathComponent("notes.txt")
        try Data([2]).write(to: unknown)
        XCTAssertFalse(ScheduledCachePolicy.stale(base.path, now: future))
        try fm.removeItem(at: unknown)
        let file = base.appendingPathComponent("data_1")
        try fm.createSymbolicLink(at: file, withDestinationURL: index)
        XCTAssertFalse(ScheduledCachePolicy.stale(base.path, now: future))
        try fm.removeItem(at: file)
        try fm.linkItem(at: index, to: file)
        XCTAssertFalse(ScheduledCachePolicy.stale(base.path, now: future))
    }
}

extension ExpandedCatalogTests {
    func testHelperCannotClaimMainAppSupportByExecutableOrTeam() throws {
        for folder in ["Application Support/Editor","Group Containers/TEAM.org.example.helper","Caches/org.example.helper"] {
            try fm.createDirectory(at: base.appendingPathComponent("Library/" + folder), withIntermediateDirectories: true)
        }
        let items = AppUninstaller(homeDirectory: base.path).findRelatedArtifacts(
            bundleId: "org.example.helper", appName: "Editor URL Handler", execName: "Editor")
        XCTAssertEqual(items.map(\.path), [base.path + "/Library/Caches/org.example.helper"])
    }
}

extension ExpandedCatalogTests {
    func testHistoricReviewRejectsOwnersHelpersRecentAndOpenFiles() throws {
        for root in ["Caches", "Logs"] {
            for id in ["org.example.absent", "org.example.installed", "org.example.open", "org.example.ignored",
                       "org.example.other", "com.apple.system", "org.example.helper", "org.example.installed.plugin"] {
                let folder = base.appendingPathComponent("Library/" + root + "/" + id)
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data(repeating: 3, count: 8192).write(to: folder.appendingPathComponent("cache"))
            }
        }
        let busy = base.path + "/Library/Logs/org.example.open/cache"
        func scan(_ now: Date) throws -> [LeftoverReview] {
            try XCTUnwrap(LeftoverReview.scan(home: base.path, now: now,
                installed: ["org.example.installed"], open: .init(openPaths: [(busy, "test")]),
                ignored: { $0.hasSuffix(".ignored") }, registered: { $0 == "org.example.other" }))
        }
        XCTAssertTrue(try scan(Date()).isEmpty)
        let result = try scan(Date().addingTimeInterval(31 * 86400))
        XCTAssertEqual(result.map(\.id), ["org.example.absent"])
        XCTAssertEqual(result.first?.entries.count, 2)
        XCTAssertGreaterThan(result.first?.bytes ?? 0, 0)
    }

    func testCompiledCodeCacheRequiresKnownNestedFiles() throws {
        let root = base.appendingPathComponent("Code Cache")
        let js = root.appendingPathComponent("js")
        let indexes = js.appendingPathComponent("index-dir")
        try fm.createDirectory(at: indexes, withIntermediateDirectories: true)
        for name in ["index", "0123456789abcdef_0", "index-dir/the-real-index"] {
            try Data([1]).write(to: js.appendingPathComponent(name))
        }
        let future = Date().addingTimeInterval(8 * 86400)
        XCTAssertFalse(ScheduledCachePolicy.stale(root.path, now: Date()))
        XCTAssertTrue(ScheduledCachePolicy.stale(root.path, now: future))
        let file = indexes.appendingPathComponent("keep")
        try Data([2]).write(to: file)
        XCTAssertFalse(ScheduledCachePolicy.stale(root.path, now: future))
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: root.appendingPathComponent("wasm"), withDestinationURL: js)
        XCTAssertFalse(ScheduledCachePolicy.stale(root.path, now: future))
    }

    func testHTTPLeavesNeverSelectProfilesOrUpdaters() throws {
        for owner in ["org.example.browser", "com.apple.private", "org.example.ShipIt"] {
            let folder = base.appendingPathComponent("Library/Caches/" + owner + "/fsCachedData")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 7, count: 130000).write(to: folder.appendingPathComponent("entry"))
            try Data([1]).write(to: folder.deletingLastPathComponent().appendingPathComponent("Cookies"))
        }
        let rules = CacheCatalog.networkCaches(home: base.path)
        XCTAssertEqual(rules.map(\.relativePath), ["Library/Caches/org.example.browser/fsCachedData"])
        XCTAssertEqual(rules.first?.risk, .review)
        XCTAssertFalse(rules.first?.preferDirectUnlink ?? true)
    }
}

extension ExpandedCatalogTests {
    func testHTTPDatabaseIsOnlyReportedAsProtectedMetadata() throws {
        let path = base.appendingPathComponent("Library/HTTPStorages/org.example.report")
        try fm.createDirectory(at: path, withIntermediateDirectories: true)
        let db = path.appendingPathComponent("httpstorages.sqlite")
        let bytes = Data(repeating: 4, count: 8192)
        try bytes.write(to: db)
        func scan() throws -> [LeftoverReview] {
            try XCTUnwrap(LeftoverReview.scan(home: base.path, now: Date().addingTimeInterval(31 * 86400),
                installed: [], open: .init(openPaths: [("/elsewhere", "test")]),
                ignored: { _ in false }, registered: { _ in false }))
        }
        let result = try scan()
        XCTAssertEqual(result.first?.includesHTTPState, true)
        XCTAssertEqual(try Data(contentsOf: db), bytes)
        try fm.createSymbolicLink(at: path.appendingPathComponent("httpstorages.sqlite-shm"), withDestinationURL: db)
        XCTAssertTrue(try scan().isEmpty)
    }
}
