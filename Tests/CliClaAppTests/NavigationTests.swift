import XCTest
import CliClaCore
@testable import CliClaApp

final class NavigationTests: XCTestCase {
    func testEverySectionHasOneDestination() {
        let sections = WorkspaceGroup.allCases.flatMap(\.sections) + [.auditLog, .settings]
        XCTAssertEqual(Set(sections), Set(AppSection.allCases))
        XCTAssertEqual(sections.count, AppSection.allCases.count)
        for group in WorkspaceGroup.allCases {
            XCTAssertTrue(group.sections.contains(group.start))
        }
    }

    @MainActor
    func testQuickCleanConfirmsOnlyUnblockedSafeItems() async {
        let vm = CleanerViewModel()
        vm.findings = [RiskLevel.safe, .review, .personal, .safe].enumerated().map { index, risk in
            Finding(path: "/tmp/example-\(index)", displayName: "Example", category: "Cache",
                    estimatedBytes: 123, risk: risk, source: .deterministicRule,
                    explanation: "", consequence: "", action: .moveToTrash,
                    isSelected: risk != .safe, isBlockedBySafety: index == 3)
        }
        vm.triggerQuickSafeClean()
        XCTAssertEqual(vm.pendingCleanup?.items, [vm.findings[0]])
        XCTAssertEqual(vm.selectedFindings.map(\.id), [vm.findings[0].id])
        XCTAssertFalse(vm.isCleaning)
    }
}
