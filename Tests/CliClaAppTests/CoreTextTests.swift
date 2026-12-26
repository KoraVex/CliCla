import XCTest
import CliClaCore
@testable import CliClaApp

final class CoreTextTests: XCTestCase {
    private func finding(_ name: String, path: String) -> Finding {
        Finding(path: path, displayName: name, category: "Инструменты разработки", estimatedBytes: 0, risk: .safe,
                source: .deterministicRule, explanation: "", consequence: "", action: .moveToTrash)
    }

    @MainActor func testBulkSelectionSkipsHintsProtectedAndPermanentRemoval() {
        func item(_ risk: RiskLevel, _ source: ClassificationSource = .deterministicRule, _ action: ActionKind = .moveToTrash) -> Finding {
            Finding(path: "/tmp/\(UUID().uuidString)", displayName: "x", category: "", estimatedBytes: 0, risk: risk,
                    source: source, explanation: "", consequence: "", action: action)
        }
        let vm = CleanerViewModel()
        func marked(_ state: Freshness.State, _ source: ClassificationSource = .deterministicRule) -> Finding {
            var marked = item(.review, source)
            marked.freshness = Freshness(state, "")
            return marked
        }
        let safe = item(.safe), review = marked(.outdated)
        let skipped = [item(.review), marked(.current), marked(.unsure), marked(.outdated, .aiEstimate), item(.review, .deterministicRule, .directUnlink), item(.personal)]
        vm.findings = [safe, review] + skipped
        vm.selectAll(Set(vm.findings.map(\.id)))
        XCTAssertEqual(Set(vm.selectedFindings.map(\.id)), [safe.id, review.id])
    }

    func testSearchFindsBothLanguages() {
        let item = finding("Кэш пакетов npm", path: "/tmp/_cacache")
        for query in ["кэш пакетов", "PACKAGE cache", "разработки", "developer tools", "_cacache"] {
            XCTAssertTrue(item.matches(query), query)
        }
        XCTAssertFalse(item.matches("Docker"))
    }

    func testRussianTextIsUnchangedAndFileNamesAreNeverTranslated() {
        for rule in DefaultRules.builtInRules {
            for text in [rule.displayName, rule.category, rule.explanation, rule.consequence] {
                XCTAssertEqual(L10n.core(text, lang: .ru), text)
            }
        }
        XCTAssertEqual(finding("Очистка Homebrew", path: "/opt/cache").title(.en), "Homebrew cleanup")
        XCTAssertEqual(finding("Очистка Homebrew", path: "/tmp/Очистка Homebrew").title(.en), "Очистка Homebrew")
    }
}
