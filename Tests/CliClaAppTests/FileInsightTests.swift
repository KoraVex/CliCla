import XCTest
import CliClaCore
@testable import CliClaApp

final class FileInsightTests: XCTestCase {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("CliClaTest-" + UUID().uuidString)
    var ignore: IgnoreListStore { IgnoreListStore(filePath: dir.appendingPathComponent("ignore.json").path) }
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    func testFinderAndBoundedTextRevalidateIdentity() throws {
        let url = dir.appendingPathComponent("notes.txt")
        try Data(String(repeating: "т", count: 2100).utf8).write(to: url)
        XCTAssertEqual(FinderTarget.parse([url]), .file(url.path))
        let q = FileQuestion(path: url.path)
        let info = try InsightFacts.collect(q, ignore: ignore)
        XCTAssertTrue(info.canReadText)
        XCTAssertEqual(try info.excerpt(q).count, 1200)
        try Data([2]).write(to: url, options: .atomic)
        XCTAssertThrowsError(try info.excerpt(q))
        XCTAssertThrowsError(try InsightFacts.collect(q, ignore: ignore))
    }

    func testSensitiveIgnoredAndSymlinkInputs() throws {
        let key = dir.appendingPathComponent("account.pem")
        try Data([1]).write(to: key)
        XCTAssertFalse(try InsightFacts.collect(.init(path: key.path), ignore: ignore).localInput)
        let alias = dir.appendingPathComponent("alias.md")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: key)
        XCTAssertNil(FinderTarget.parse([alias]))
        XCTAssertThrowsError(try InsightFacts.collect(.init(path: alias.path), ignore: ignore))
        let note = dir.appendingPathComponent("file.md")
        try Data([3]).write(to: note)
        ignore.savePaths([note.path])
        let info = try InsightFacts.collect(.init(path: note.path), ignore: ignore)
        XCTAssertFalse(info.localInput)
        XCTAssertFalse(info.canReadText)
    }

    func testFolderSampleOmitsNamesAndRecognizesCode() throws {
        try Data([1]).write(to: dir.appendingPathComponent("Package.swift"))
        try Data([1]).write(to: dir.appendingPathComponent("confidential.pdf"))
        let facts = try InsightFacts.collect(.init(path: dir.path), ignore: ignore)
        XCTAssertTrue(facts.project)
        XCTAssertFalse(facts.sample.contains("confidential"))
        XCTAssertFalse(facts.canReadText)
    }

    func testExistingScheduleLosesDeletionAuthorityUntilConfirmed() throws {
        let name = "CliClaTests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let old = CacheSchedule(days: 7, paths: [dir.path], last: Date(timeIntervalSince1970: 100))
        store.set(try JSONEncoder().encode(old), forKey: "cacheSchedule")
        let current = CacheSchedule.load(from: store)
        XCTAssertEqual(current.days, 7)
        XCTAssertTrue(current.paths.isEmpty)
        XCTAssertTrue(store.bool(forKey: "scheduleNeedsReview"))
        XCTAssertFalse(current.isDue(at: old.last.addingTimeInterval(604799)))
        XCTAssertTrue(current.isDue(at: old.last.addingTimeInterval(604800)))
        XCTAssertEqual(CacheSchedule.nextDelay(due: true, completed: false), 60)
        XCTAssertEqual(CacheSchedule.nextDelay(due: true, completed: true), 900)
        store.set(Data([0]), forKey: "cacheSchedule.confirmed.v2")
        XCTAssertEqual(CacheSchedule.load(from: store).days, 0)
    }
}

extension FileInsightTests {
    func testMissingScheduleIsStableBetweenPreviewAndTrial() throws {
        let name = "CliClaTests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let first = CacheSchedule.load(from: store)
        XCTAssertEqual(first, CacheSchedule.load(from: store))
        XCTAssertFalse(first.due)
        XCTAssertTrue(first.paths.isEmpty)
    }
}

extension FileInsightTests {
    func testPDFInputOmitsProjectHintsAndRequiresExplicitExcerpt() throws {
        let pdf = dir.appendingPathComponent("example.pdf")
        try Data().write(to: pdf)
        let facts = try InsightFacts.collect(FileQuestion(path: pdf.path), ignore: ignore)
        XCTAssertEqual(LocalFileInsight.inputFields(facts, excerpt: nil), ["name": "example.pdf", "type": "PDF"])
        XCTAssertEqual(LocalFileInsight.inputFields(facts, excerpt: "Agreement")["text"], "Agreement")
    }

    func testInvalidPDFNeverFallsBackToRawBytes() throws {
        let pdf = dir.appendingPathComponent("invalid.pdf")
        try Data("private text".utf8).write(to: pdf)
        let q = FileQuestion(path: pdf.path)
        let facts = try InsightFacts.collect(q, ignore: ignore)
        XCTAssertTrue(facts.canReadText)
        XCTAssertThrowsError(try facts.excerpt(q))
    }
}
