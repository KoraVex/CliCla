import XCTest
import CliClaCore
@testable import CliClaApp

final class DiscoveryUITests: XCTestCase {
    func testTileAreaAndBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 720, height: 210)
        let sizes = [55.0,25,10,6,3,1]
        let frames = TileLayout.frames(sizes, in: bounds)
        XCTAssertEqual(frames.count, sizes.count)
        for (i,frame) in frames.enumerated() {
            XCTAssertTrue(bounds.insetBy(dx: -0.01, dy: -0.01).contains(frame))
            XCTAssertEqual(frame.width * frame.height, sizes[i] * 1512, accuracy: 0.01)
            for other in frames.prefix(i) {
                XCTAssertFalse(frame.insetBy(dx: 0.01, dy: 0.01).intersects(other))
            }
        }
    }

    func testNearTextSkipsIdenticalIgnoredAndLinkedFiles() throws {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("CliClaTest-" + UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let ignore = IgnoreListStore(filePath: folder.appendingPathComponent("ignore.json").path)
        let words = (0..<80).map { "word" + String($0) }.joined(separator: " ")
        for (name, suffix) in [("a.txt",""), ("b.md"," extra"), ("exact.txt",""), ("ignore.txt"," more")] {
            try Data((words + suffix).utf8).write(to: folder.appendingPathComponent(name))
        }
        try fm.createSymbolicLink(at: folder.appendingPathComponent("link.txt"), withDestinationURL: folder.appendingPathComponent("a.txt"))
        _ = ignore.add(path: folder.appendingPathComponent("ignore.txt").path)
        let result = try SimilarScan.run(folder, ignore: ignore)
        XCTAssertEqual(result.files, 3)
        XCTAssertEqual(result.pairs.count, 1)
        XCTAssertGreaterThanOrEqual(result.pairs.first?.score ?? 0, 90)
        try Data("invalid".utf8).write(to: URL(fileURLWithPath: ignore.filePath))
        XCTAssertThrowsError(try SimilarScan.run(folder, ignore: ignore))
    }
}
