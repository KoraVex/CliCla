import XCTest
@testable import CliClaCore

final class MetalShaderCacheTests: XCTestCase {
    private var root = ""
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = "/private/tmp/" + UUID().uuidString
        for (path, name) in [("com.studio.my-game/com.apple.metal/32024", "libraries.data"),
                             ("com.studio.my-game/com.apple.metal/16777235_275", "functions1.list"),
                             ("com.apple.Safari/com.apple.metal/32024", "libraries.data"),
                             ("com.other.tool/com.apple.metalfe/2BKINN56YLNXP", "monolithic_metal.pcm")] {
            try fm.createDirectory(atPath: root + "/" + path, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: URL(fileURLWithPath: root + "/" + path + "/" + name))
        }
    }
    override func tearDown() { try? fm.removeItem(atPath: root) }

    private func found(after days: Double = 0, running: Bool = false) -> [CleanupRule] {
        MetalShaderCache.discover(root: root, now: Date().addingTimeInterval(days * 86400), running: { _ in running })
            .map(\.0).sorted { $0.id < $1.id }
    }

    func testOnlyStaleIdleThirdPartyCachesAreSafe() {
        XCTAssertEqual(found().map(\.risk), [.review, .review])
        XCTAssertEqual(found(after: 30).map(\.risk), [.safe, .safe])
        XCTAssertEqual(found(after: 30, running: true).map(\.risk), [.review, .review])
        XCTAssertFalse(found(after: 30).contains { $0.id.contains("com.apple.Safari") })
        XCTAssertTrue(found().contains { $0.displayName.hasPrefix("my game") })
    }

    func testUnknownContentBlocksTheWholeFolder() throws {
        let cache = root + "/com.studio.my-game/com.apple.metal"
        XCTAssertTrue(MetalShaderCache.ready(cache, root: root, running: { _ in false }))
        XCTAssertFalse(MetalShaderCache.ready(cache, root: root, running: { _ in true }))
        XCTAssertFalse(MetalShaderCache.ready(cache, root: "/private/tmp/other", running: { _ in false }))
        for name in ["/save.dat", "/32024/notes.txt"] {
            try Data().write(to: URL(fileURLWithPath: cache + name))
            XCTAssertNil(MetalShaderCache.lastUse(cache))
            try fm.removeItem(atPath: cache + name)
        }
        try fm.createSymbolicLink(atPath: cache + "/32024/functions.data", withDestinationPath: "/etc/hosts")
        XCTAssertFalse(MetalShaderCache.ready(cache, root: root, running: { _ in false }))
    }

    func testLensReportsNestedContentsWithCorrectTotals() throws {
        let home = root + "/lens"
        for (path, size) in [("a/b/c/big.bin", 3), ("a/file.bin", 2), ("a/small.txt", 0), ("d/other.bin", 1), ("Tool.app/Contents/x.bin", 2)] {
            let url = URL(fileURLWithPath: home + "/" + path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: max(10, size * 1_100_000)).write(to: url)
        }
        let top = SpaceLensScanner().inspectDirectory(path: home)
        XCTAssertEqual(top.map(\.name), ["a", "Tool.app", "d"])
        let a = try XCTUnwrap(top.first)
        XCTAssertEqual(a.fileCount, 3)
        XCTAssertEqual(a.children.map(\.name), ["b", "file.bin"])
        XCTAssertEqual(a.children[0].children.map(\.name), ["c"])
        XCTAssertGreaterThan(a.allocatedBytes, a.children.reduce(0) { $0 + $1.allocatedBytes })
        XCTAssertTrue(top[1].children.isEmpty, "A package is one object")
        XCTAssertEqual(SpaceLensScanner().inspectDirectory(path: home, levels: 0).map(\.allocatedBytes), top.map(\.allocatedBytes))
    }

    func testFolderMapOpensFoldersOnExternalDisks() {
        let usual = DiskScanner.Options().excludedPrefixes
        XCTAssertFalse(SpaceLensScanner.exclusions(usual, opening: "/Volumes/Disk/home").contains("/Volumes"))
        XCTAssertTrue(SpaceLensScanner.exclusions(usual, opening: "/Volumes/Disk/home").contains("/System"))
        XCTAssertEqual(SpaceLensScanner.exclusions(usual, opening: "/"), usual, "The map of the Mac must not walk other disks")
        XCTAssertEqual(SpaceLensScanner.exclusions(usual, opening: "/Users"), usual)
    }
}
