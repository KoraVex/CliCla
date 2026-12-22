import XCTest
import SwiftUI
import CliClaCore
@testable import CliClaApp

final class CleanupConfirmationTests: XCTestCase {
    private func sample() -> [Finding] {
        let names = ["Кэш браузеров Puppeteer", "Кэш браузеров Playwright", "Кэш сборок Xcode", "Кэш загрузок Homebrew"]
        return names.enumerated().map { index, name in
            let command = ActionKind.nativeCommand(executable: "brew", arguments: ["cleanup", "--prune=all"],
                                                    displayCommand: "brew cleanup --prune=all")
            return Finding(path: "/tmp/example-\(index)", displayName: name, category: "Cache",
                           estimatedBytes: Int64([420, 618, 1250, 350][index]) * 1_000_000,
                           risk: .safe, source: .deterministicRule, explanation: "", consequence: "",
                           action: index == 3 ? command : .directUnlink, isSelected: true)
        }
    }

    @MainActor
    func testMixedSelectionAndLongList() async {
        let items = sample()
        let request = CleanupRequest(items: items)
        XCTAssertEqual(request.sections.map(\.method), [.permanent, .command])
        XCTAssertEqual(request.sections.map(\.items.count), [3, 1])
        var heights: [CGFloat] = []
        for count in [1, 4, 48] {
            let list = (0..<count).map { _ in sample()[0] }
            let sheet = CleanupConfirmationSheet(request: count == 4 ? request : CleanupRequest(items: list),
                                                 language: .ru, cancel: {}, confirm: {})
            let view = NSHostingView(rootView: sheet)
            let size = view.fittingSize
            XCTAssertEqual(size.width, 544)
            XCTAssertLessThan(size.height, 544)
            heights.append(size.height)
        }
        XCTAssertLessThan(heights[0], heights[1])
        XCTAssertGreaterThanOrEqual(heights[2], heights[1])
    }

    @MainActor
    func testChangedSelectionRequiresFreshConfirmation() async {
        let vm = CleanerViewModel()
        vm.findings = sample()
        vm.requestCleanupConfirmation()
        let request = vm.pendingCleanup
        vm.findings.removeLast()
        await vm.executeSelectedCleanup(confirmed: request)
        XCTAssertTrue(vm.lastCleanupResults.isEmpty)
        XCTAssertNotNil(vm.errorBanner)
    }
}
