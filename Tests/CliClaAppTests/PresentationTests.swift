import XCTest
import SwiftUI
import CliClaCore
@testable import CliClaApp

final class PresentationTests: XCTestCase {
    @MainActor
    func testCleanupSummaryDistinguishesPermanentRemoval() async {
        let vm = CleanerViewModel()
        let summary = vm.actionSummary([.moveToTrash, .moveToTrash, .directUnlink])
        XCTAssertTrue(summary.contains("2"))
        XCTAssertTrue(summary.contains("1"))
        XCTAssertTrue(summary.contains("0"))
    }

    @MainActor
    func testAISettingsAndInspectorLayout() async {
        let vm = CleanerViewModel()
        vm.settingsPage = .ai
        let settings = NSHostingView(rootView: SettingsView(vm: vm).frame(width: 960, height: 620))
        settings.layoutSubtreeIfNeeded()
        XCTAssertEqual(settings.fittingSize.width, 960)
        let payload = PrivacySanitizer().buildPayload(nodes: [])
        let inspector = NSHostingView(rootView: PayloadInspectorSheet(payload: payload))
        inspector.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(inspector.fittingSize.width, 660)
    }
}
