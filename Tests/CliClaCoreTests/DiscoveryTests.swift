import XCTest
@testable import CliClaCore

final class DiscoveryTests: XCTestCase {
    func testGoCacheRejectsUnknownFilesAndLinks() throws {
        let home = "/private/tmp/" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: home) }
        let root = home + "/Library/Caches/Example/build-tools/arm64-0123456789abcdef/gocache"
        let fm = FileManager.default
        for n in 0..<256 {
            try fm.createDirectory(atPath: root + String(format: "/%02x", n), withIntermediateDirectories: true)
        }
        let file = root + "/00/" + String(repeating: "0", count: 64) + "-a"
        try Data("0".utf8).write(to: URL(fileURLWithPath: root + "/trim.txt"))
        try Data("data".utf8).write(to: URL(fileURLWithPath: file))
        XCTAssertEqual(GoBuildCache.discover(home: home).first?.risk, .review)
        XCTAssertTrue(GoBuildCache.valid(root))
        let readme = URL(fileURLWithPath: root + "/README")
        let standard = """
        This directory holds cached build artifacts from the Go build system.
        Run "go clean -cache" if the directory is getting too large.
        Run "go clean -fuzzcache" to delete the fuzz cache.
        See go.dev to learn more about Go.

        """
        try Data(standard.utf8).write(to: readme)
        XCTAssertTrue(GoBuildCache.valid(root))
        try Data("personal".utf8).write(to: readme)
        XCTAssertFalse(GoBuildCache.valid(root))
        try fm.removeItem(at: readme)
        try fm.createSymbolicLink(atPath: file + "x", withDestinationPath: file)
        XCTAssertFalse(GoBuildCache.valid(root))
        try fm.removeItem(atPath: file + "x")
        try fm.linkItem(atPath: file, toPath: home + "/other")
        XCTAssertFalse(GoBuildCache.valid(root))
        try fm.removeItem(atPath: home + "/other")
        try Data().write(to: URL(fileURLWithPath: root + "/notes"))
        XCTAssertFalse(GoBuildCache.valid(root))
    }
}
