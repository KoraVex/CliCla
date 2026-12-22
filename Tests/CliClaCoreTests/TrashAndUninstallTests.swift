import XCTest
@testable import CliClaCore

final class TrashAndUninstallTests: XCTestCase {
    let fm = FileManager.default
    var root = ""
    override func setUpWithError() throws {
        root = "/private/tmp/" + UUID().uuidString
        try fm.createDirectory(atPath: root, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws {
        chmod(root + "/locked", 0o755)
        try fm.removeItem(atPath: root)
    }

    @discardableResult private func file(_ path: String, _ text: String = "data") throws -> String {
        let full = root + "/" + path
        try fm.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: full))
        return full
    }
    private func app(_ path: String, _ id: String) throws {
        try file(path + "/Contents/Info.plist")
        try PropertyListEncoder().encode(["CFBundleIdentifier": id, "CFBundleName": (path as NSString).lastPathComponent])
            .write(to: URL(fileURLWithPath: root + "/" + path + "/Contents/Info.plist"))
    }
    private var executor: ActionExecutor {
        ActionExecutor(auditLogger: AuditLogger(logFilePath: root + "/audit.jsonl"),
                       ignoreStore: IgnoreListStore(filePath: root + "/ignore.json"))
    }
    private let quiet = ContextEnricher.OpenFilesSnapshot(openPaths: [("/other", "test")])

    // MARK: Uninstaller

    func testAppsInVendorFoldersAreFoundButNotAppsInsideApps() throws {
        try app("Apps/Top.app", "org.example.top")
        try app("Apps/Vendor Suite 2026/Editor.app", "org.example.editor")
        try app("Apps/Top.app/Contents/Helpers/Inner.app", "org.example.top.inner")
        try app("Elsewhere/Linked.app", "org.example.linked")
        try fm.createSymbolicLink(atPath: root + "/Apps/Link", withDestinationPath: root + "/Elsewhere")
        let ids = AppUninstaller(homeDirectory: root, systemLibrary: root + "/System")
            .discoverInstalledApps(appDirectories: [root + "/Apps"]).map(\.bundleId)
        XCTAssertEqual(Set(ids), ["org.example.top", "org.example.editor"])
        XCTAssertNil(AppUninstaller.bundles(in: root + "/absent"))
    }

    func testRelatedFilesCoverExtensionsScriptsAndSystemItems() throws {
        try app("Apps/Tool.app", "org.example.tool")
        try app("Apps/Tool.app/Contents/PlugIns/Share.appex", "org.example.tool.share")
        try app("Apps/Tool.app/Contents/PlugIns/Alien.appex", "org.other.widget")
        let host = "Library/Preferences/ByHost/org.example.tool.12345678-1234-1234-1234-123456789ABC.plist"
        let own = [host, "Library/Containers/org.example.tool.share/data", "Library/Application Scripts/org.example.tool/run",
                   "Library/Caches/org.example.tool.ShipIt/update"]
        let system = ["System/LaunchDaemons/org.example.tool.helper.plist", "System/PrivilegedHelperTools/org.example.tool.helper"]
        let foreign = ["Library/Containers/org.other.widget/data", "Library/Group Containers/group.org.example.tool/data",
                       "Library/Preferences/ByHost/org.example.tool.other.plist", "System/LaunchDaemons/org.example.toolbox.plist",
                       "Library/Containers/org.example.tool.unknown/data"]
        for path in own + system + foreign { try file(path) }

        let tool = AppUninstaller(homeDirectory: root, systemLibrary: root + "/System")
        let found = try XCTUnwrap(tool.discoverInstalledApps(appDirectories: [root + "/Apps"]).first)
        XCTAssertEqual(Set(found.relatedPaths.filter { !$0.needsAdministrator }.map(\.path)),
                       Set([own[0]].map { root + "/" + $0 } + own.dropFirst().map { (root + "/" + $0 as NSString).deletingLastPathComponent }))
        XCTAssertEqual(Set(found.relatedPaths.filter(\.needsAdministrator).map(\.path)), Set(system.map { root + "/" + $0 }))
        let plan = tool.buildUninstallFindings(for: found).map(\.path)
        XCTAssertEqual(plan.count, 1 + own.count)
        XCTAssertFalse(plan.contains { $0.contains("/System/") })
    }

    func testAppOwnedByAdministratorIsNotOfferedForRemoval() throws {
        try app("locked/Tool.app", "org.example.tool")
        try file("Library/Caches/org.example.tool/a")
        chmod(root + "/locked", 0o555)
        let tool = AppUninstaller(homeDirectory: root, systemLibrary: root + "/System")
        let found = try XCTUnwrap(tool.discoverInstalledApps(appDirectories: [root + "/locked"]).first)
        XCTAssertTrue(found.needsAdministrator)
        XCTAssertEqual(tool.buildUninstallFindings(for: found).map(\.path), [root + "/Library/Caches/org.example.tool"])
    }

    // MARK: Trash

    func testOnlyConfirmedItemsLeaveTheTrash() async throws {
        let bin = TrashBin(directory: root + "/.Trash")
        try file(".Trash/old/a")
        try file(".Trash/repo/.git/HEAD")
        try file(".Trash/repo/work")
        try file(".Trash/changed")
        let target = try file("keep/important")
        try fm.createSymbolicLink(atPath: root + "/.Trash/link", withDestinationPath: root + "/keep")
        let items = try XCTUnwrap(bin.contents())
        XCTAssertEqual(items.count, 4)
        // After the question: one item is replaced, another one arrives.
        try fm.removeItem(atPath: root + "/.Trash/changed")
        try file(".Trash/changed", "a different file")
        try file(".Trash/late")

        let results = await executor.emptyTrash(items, bin: bin, open: quiet)
        XCTAssertEqual(Set(results.filter(\.succeeded).map { ($0.path as NSString).lastPathComponent }), ["old", "link"])
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: bin.directory)), ["repo", "changed", "late"])
        XCTAssertTrue(fm.fileExists(atPath: root + "/.Trash/repo/work"))
        XCTAssertTrue(fm.fileExists(atPath: target))
        let logged = await AuditLogger(logFilePath: root + "/audit.jsonl").readHistory()
        XCTAssertEqual(logged.count, 4)
    }

    func testTrashIsNotEmptiedWhileInUseOrOutsideItsFolder() async throws {
        let bin = TrashBin(directory: root + "/.Trash")
        let busy = try file(".Trash/busy/a")
        let items = try XCTUnwrap(bin.contents())
        let open = ContextEnricher.OpenFilesSnapshot(openPaths: [(busy, "Editor")])
        let inUse = await executor.emptyTrash(items, bin: bin, open: open)
        let unknown = await executor.emptyTrash(items, bin: bin, open: .init(openPaths: []))
        let elsewhere = await executor.emptyTrash(items, bin: TrashBin(directory: root + "/other"), open: quiet)
        XCTAssertFalse((inUse + unknown + elsewhere).contains { $0.succeeded })
        XCTAssertTrue(fm.fileExists(atPath: busy))
        XCTAssertNil(TrashBin(directory: root + "/absent").contents())
    }

    // MARK: Restoring after a restart

    private func receipt(_ original: String, _ trashed: String) throws -> TrashReceipt {
        let identity = try XCTUnwrap(FileIdentity(path: root + "/" + original))
        let parent = try XCTUnwrap(FileIdentity(path: (root + "/" + original as NSString).deletingLastPathComponent))
        try fm.createDirectory(atPath: (root + "/" + trashed as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try fm.moveItem(atPath: root + "/" + original, toPath: root + "/" + trashed)
        return try XCTUnwrap(TrashReceipt(original: root + "/" + original, trashed: root + "/" + trashed,
                                          expected: identity, parent: parent))
    }

    func testHistorySurvivesRestartAndRestores() async throws {
        try file("files/one", "first"); try file("files/two", "second")
        let store = root + "/trash.json"
        await TrashHistory(filePath: store).record([
            TrashRecord(bytes: 5, receipt: try receipt("files/one", ".Trash/one")),
            TrashRecord(bytes: 6, receipt: try receipt("files/two", ".Trash/two"))])

        let later = TrashHistory(filePath: store)
        let records = await later.records()
        XCTAssertEqual(records.map { ($0.path as NSString).lastPathComponent }, ["two", "one"])
        try file("files/two", "recreated")
        do { try await later.restore(records[0]); XCTFail("must not overwrite") } catch {}
        XCTAssertEqual(try String(contentsOfFile: root + "/files/two", encoding: .utf8), "recreated")
        try await later.restore(records[1])
        XCTAssertEqual(try String(contentsOfFile: root + "/files/one", encoding: .utf8), "first")
        let left = await later.records()
        XCTAssertEqual(left.map(\.id), [records[0].id])
        try fm.removeItem(atPath: root + "/.Trash/two")
        let none = await later.records()
        XCTAssertTrue(none.isEmpty)
    }

    func testEditedHistoryCannotMoveFilesFromOrdinaryFolders() async throws {
        try file("files/one")
        let store = root + "/trash.json"
        await TrashHistory(filePath: store).record([TrashRecord(bytes: 1, receipt: try receipt("files/one", "Documents/one"))])
        let history = TrashHistory(filePath: store)
        let records = await history.records()
        XCTAssertEqual(records.count, 1)
        do { try await history.restore(records[0]); XCTFail("not a Trash folder") } catch {}
        XCTAssertTrue(fm.fileExists(atPath: root + "/Documents/one"))
    }

    // MARK: AI defaults

    func testRetiredDefaultModelsAreReplacedAndOwnChoiceStays() {
        XCTAssertEqual(AIProviderKind.openAI.current("gpt-4o-mini"), AIProviderKind.openAI.defaultModel)
        XCTAssertEqual(AIProviderKind.openRouter.current("google/gemini-2.5-flash"), AIProviderKind.openRouter.defaultModel)
        XCTAssertEqual(AIProviderKind.anthropic.current("claude-sonnet-5-6"), "claude-sonnet-5-6")
        for kind in AIProviderKind.allCases { XCTAssertEqual(kind.current(kind.defaultModel), kind.defaultModel) }
    }
}
