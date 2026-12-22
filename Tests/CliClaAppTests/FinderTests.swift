import XCTest
import AppKit
@testable import CliClaApp

final class FinderTests: XCTestCase {
    func testFinderScope() {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        XCTAssertNil(FinderTarget.parse([home]))
        XCTAssertNil(FinderTarget.parse([home.appendingPathComponent("Library")]))
        XCTAssertNil(FinderTarget.parse([URL(fileURLWithPath: "/Applications")]))
        XCTAssertNil(FinderTarget.parse([URL(string: "https://example.org")!]))
        XCTAssertNil(FinderTarget.parse([URL(string: "file://evil/Applications/Fake.app")!]))
        XCTAssertNil(FinderTarget.parse([home, home]))
    }

    @MainActor func testServiceSignatureAndRejection() async {
        let service = CliClaDelegate()
        XCTAssertTrue(service.responds(to: NSSelectorFromString("inspectInCliCla:userData:error:")))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var error: NSString?
        board.writeObjects([URL(fileURLWithPath: "/") as NSURL])
        service.inspectInCliCla(board, userData: nil, error: &error)
        XCTAssertNotNil(error)
        XCTAssertNil(service.vm.pendingCleanup)
        XCTAssertTrue(service.vm.lastCleanupResults.isEmpty)
    }

    func testScheduleDefaultsAndCadence() throws {
        XCTAssertFalse(CacheSchedule().due)
        XCTAssertFalse(CacheSchedule(days: 1).due)
        let past = Date().addingTimeInterval(-86500)
        let daily = CacheSchedule(days: 1, last: past)
        XCTAssertTrue(daily.due)
        XCTAssertTrue(daily.paths.isEmpty)
        XCTAssertFalse(CacheSchedule(days: 7, last: past).due)
        XCTAssertFalse(CacheSchedule(days: -1, last: past).due)
        XCTAssertEqual(try JSONDecoder().decode(CacheSchedule.self, from: JSONEncoder().encode(daily)), daily)
        XCTAssertFalse(CleanerViewModel.validID("../Caches"))
        XCTAssertFalse(CleanerViewModel.validID("com.apple.test"))
        XCTAssertTrue(CleanerViewModel.validID("org.example.Test"))
    }
}
