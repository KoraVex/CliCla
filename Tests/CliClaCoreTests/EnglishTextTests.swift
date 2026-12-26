import XCTest
@testable import CliClaCore

final class EnglishTextTests: XCTestCase {
    private func cyrillic(_ text: String) -> Bool { text.range(of: "[а-яА-ЯёЁ]", options: .regularExpression) != nil }

    private func assertEnglish(_ texts: [String], _ owner: String, line: UInt = #line) {
        for text in texts {
            let english = EnglishText.translate(text)
            XCTAssertFalse(cyrillic(english), "\(owner) has no English text: \(text)", line: line)
            XCTAssertEqual(english.isEmpty, text.isEmpty, owner, line: line)
        }
    }

    private func assertEnglish(_ rules: [CleanupRule], line: UInt = #line) {
        for rule in rules {
            assertEnglish([rule.displayName, rule.category, rule.explanation, rule.consequence], rule.id, line: line)
        }
    }

    func testEveryBuiltInRuleHasEnglishText() {
        XCTAssertGreaterThan(DefaultRules.builtInRules.count, 100)
        assertEnglish(DefaultRules.builtInRules)
    }

    func testEveryDiscoveredRuleHasEnglishText() throws {
        let fm = FileManager.default
        let root = "/private/tmp/" + UUID().uuidString
        defer { try? fm.removeItem(atPath: root) }
        func make(_ path: String, _ file: String? = nil) throws {
            try fm.createDirectory(atPath: root + "/" + path, withIntermediateDirectories: true)
            if let file { try Data("x".utf8).write(to: URL(fileURLWithPath: root + "/" + path + "/" + file)) }
        }
        try make("Library/Caches/org.example.app/WebKit/NetworkCache")
        try make("Library/Caches/org.example.app/fsCachedData")
        try make("Library/Caches/tool/build-tools/arm64-0123456789abcdef/gocache")
        try make("Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/appstore/account-1/postbox/media")
        try make("metal/com.studio.game/com.apple.metal/32024", "libraries.data")
        try make("metal/com.studio.game/com.apple.metalfe/2BKINN56YLNXP", "a.pcm")

        try make("Library/Caches/JetBrains/Rider2026.1/index")

        let jetBrains = CacheCatalog.jetBrainsCaches(home: root)
        XCTAssertEqual(jetBrains.count, 1)
        let network = CacheCatalog.networkCaches(home: root)
        let go = GoBuildCache.discover(home: root)
        let media = CacheCatalog.telegramMedia(home: root)
        XCTAssertEqual([network.count, go.count, media.count], [2, 1, 1])
        assertEnglish(network + go + media + jetBrains)
        for running in [true, false] {
            let metal = MetalShaderCache.discover(root: root + "/metal", running: { _ in running }).map(\.0)
            XCTAssertEqual(metal.count, 2)
            assertEnglish(metal)
        }
    }

    /// Reads the sources, so a new Russian phrase without a translation fails here.
    func testEveryCoreMessageHasEnglishText() throws {
        let core = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/CliClaCore")
        // Fragments joined to an application name (covered by the rule tests), a separator, and the inert exported script.
        let skipped: Set<String> = [" · сеть", " · загрузки расширений", " · журналы", " · обновления", " · кэш графики", " · модули Metal",
                                    "Codex · браузер · ", "Игры", "Медиатека iCloud", " и ",
                                    "# CliCla — только для просмотра. Скрипт ничего не удаляет."]
        let minimum = ["Rules/DefaultRules.swift": 100, "Rules/CacheCatalog.swift": 80, "Rules/MetalShaderCache.swift": 4,
                       "Rules/GoBuildCache.swift": 3, "Rules/RulesEngine.swift": 12, "Executor/ActionExecutor.swift": 25,
                       "Executor/DirectUnlink.swift": 1, "Executor/TrashBin.swift": 5, "Safety/SafetyGuard.swift": 10,
                       "Scanner/SystemMetricsCollector.swift": 18,
                       "CliClaOrchestrator.swift": 4, "AI/AIAnalyzer.swift": 12, "Monitor/DiskMonitor.swift": 3,
                       "Updater/GitHubReleaseUpdater.swift": 15, "Updater/LocalRepoUpdater.swift": 4,
                       "Scanner/LargeFilesScanner.swift": 6, "Scanner/TemporaryFiles.swift": 6,
                       "Scanner/GitWorktrees.swift": 8, "Scanner/SystemLeftovers.swift": 8,
                       "Projects/Freshness.swift": 3, "Projects/FreshnessReview.swift": 14, "Scanner/ProjectArtifactsScanner.swift": 8]
        for (file, count) in minimum {
            let source = try String(contentsOf: core.appendingPathComponent(file), encoding: .utf8)
            let found = Self.literals(in: source).filter { cyrillic($0) }
            XCTAssertGreaterThanOrEqual(found.count, count, file)
            assertEnglish(found.filter { !skipped.contains($0) && !DefaultRules.retiredConsequences.contains($0) }, file)
        }
    }

    /// String literals with every interpolation replaced by "X"; literals nested in an interpolation come separately.
    private static func literals(in source: String) -> [String] {
        var found: [String] = []
        for line in source.split(separator: "\n") where !line.drop(while: { $0 == " " }).hasPrefix("//") {
            let chars = Array(line)
            var index = 0
            func literal() {
                var text = ""
                index += 1
                while index < chars.count, chars[index] != "\"" {
                    guard chars[index] == "\\", index + 1 < chars.count else {
                        text.append(chars[index])
                        index += 1
                        continue
                    }
                    let isInterpolation = chars[index + 1] == "("
                    index += 2
                    guard isInterpolation else { continue }
                    text.append("X")
                    var depth = 1
                    while index < chars.count, depth > 0 {
                        if chars[index] == "\"" { literal(); continue }
                        if chars[index] == "(" { depth += 1 }
                        if chars[index] == ")" { depth -= 1 }
                        index += 1
                    }
                }
                index += 1
                found.append(text)
            }
            while index < chars.count { if chars[index] == "\"" { literal() } else { index += 1 } }
        }
        return found
    }

    func testLiteralReaderSeesInterpolations() {
        XCTAssertEqual(Self.literals(in: #"f("а \(b.joined(separator: " и ")) в", "г") // x"#), [" и ", "а X в", "г"])
    }

    func testValuesInsideMessagesArePreserved() {
        let cases = [
            "Заблокировано SafetyGuard: Симлинк ведёт в защищённый путь (/Users/я/.ssh): Защищённый системный или приватный путь (/Users/я/.ssh).":
                "Blocked by SafetyGuard: The symlink leads to a protected path (/Users/я/.ssh): Protected system or private path (/Users/я/.ssh).",
            "[DRY-RUN] В Корзину → /tmp/Игры · сеть": "[DRY-RUN] Move to Trash → /tmp/Игры · сеть",
            "[DRY-RUN] Команда: brew cleanup → /tmp/a": "[DRY-RUN] Command: brew cleanup → /tmp/a",
            "Ошибка (2): отказ": "Error (2): отказ",
            "Размер кэша 1,2 ГБ. Пробный запуск Homebrew нашёл объектов: 7. Показана оценка менеджера.":
                "Cache size: 1,2 GB. Items found by the Homebrew dry run: 7. The size shown is Homebrew's own estimate.",
            "Свой текст пользователя": "Свой текст пользователя", "": ""
        ]
        for (russian, english) in cases { XCTAssertEqual(EnglishText.translate(russian), english) }
    }

    func testGuardWarningsAreTranslated() {
        for (dirty, unpushed) in [(true, false), (false, true), (true, true)] {
            let finding = SafetyGuard(homeDirectory: "/private/tmp/home").enforce(on: Finding(
                path: "/private/tmp/home/.ssh/key", displayName: "a", category: "", estimatedBytes: 0, risk: .safe,
                source: .deterministicRule, explanation: "", consequence: "", action: .directUnlink,
                context: EnrichmentContext(openByProcesses: ["Tool"], isGitDirty: dirty, hasUnpushedCommits: unpushed)))
            XCTAssertEqual(finding.warnings.count, 3)
            assertEnglish(finding.warnings, "SafetyGuard")
        }
    }
}
