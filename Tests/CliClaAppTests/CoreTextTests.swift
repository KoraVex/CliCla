import XCTest
import CliClaCore
@testable import CliClaApp

final class CoreTextTests: XCTestCase {
    private func finding(_ name: String, path: String) -> Finding {
        Finding(path: path, displayName: name, category: "Инструменты разработки", estimatedBytes: 0, risk: .safe,
                source: .deterministicRule, explanation: "", consequence: "", action: .moveToTrash)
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
