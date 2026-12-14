import Foundation

public struct CleanupRule: Codable, Sendable, Identifiable {
    public let id: String
    /// Relative to `~` (e.g. ".cache/puppeteer") or glob-like suffix match.
    public let relativePath: String
    public let displayName: String
    public let category: String
    public let risk: RiskLevel
    public let explanation: String
    public let consequence: String
    public let preferDirectUnlink: Bool
    public let minBytes: Int64

    public init(
        id: String,
        relativePath: String,
        displayName: String,
        category: String,
        risk: RiskLevel,
        explanation: String,
        consequence: String,
        preferDirectUnlink: Bool = false,
        minBytes: Int64 = 1024 * 1024
    ) {
        self.id = id
        self.relativePath = relativePath
        self.displayName = displayName
        self.category = category
        self.risk = risk
        self.explanation = explanation
        self.consequence = consequence
        self.preferDirectUnlink = preferDirectUnlink
        self.minBytes = minBytes
    }
}

public enum DefaultRules {
    public static func loadRules(customJSONPath: String? = nil) -> [CleanupRule] {
        if let customJSONPath,
           let data = FileManager.default.contents(atPath: customJSONPath),
           let decoded = try? JSONDecoder().decode([CleanupRule].self, from: data),
           !decoded.isEmpty {
            return decoded
        }

        let defaultOverride = "\(NSHomeDirectory())/Library/Application Support/CliCla/rules.json"
        if let data = FileManager.default.contents(atPath: defaultOverride),
           let decoded = try? JSONDecoder().decode([CleanupRule].self, from: data),
           !decoded.isEmpty {
            return decoded
        }

        return builtInRules
    }

    public static let builtInRules: [CleanupRule] = [
        // --- Risk A: 100% Regenerable Dev & AI Caches ---
        CleanupRule(
            id: "cache.puppeteer",
            relativePath: ".cache/puppeteer",
            displayName: "Кэш браузеров Puppeteer",
            category: "AI и Dev кэши",
            risk: .safe,
            explanation: "Скачанные бинарники Chromium для Puppeteer.",
            consequence: "Автоматически перекачаются при следующем запуске Puppeteer.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.playwright",
            relativePath: "Library/Caches/ms-playwright",
            displayName: "Кэш браузеров Playwright",
            category: "AI и Dev кэши",
            risk: .safe,
            explanation: "Скачанные браузеры Chromium/WebKit/Firefox для Playwright.",
            consequence: "Перекачаются командой `playwright install` при необходимости.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.huggingface",
            relativePath: ".cache/huggingface",
            displayName: "Кэш моделей HuggingFace",
            category: "AI и Dev кэши",
            risk: .safe,
            explanation: "Закэшированные веса и токенизаторы моделей HuggingFace.",
            consequence: "Модели скачаются повторно при обращении.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.claude",
            relativePath: "Library/Application Support/Claude/Cache.noindex",
            displayName: "Кэш Claude Desktop",
            category: "AI и Dev кэши",
            risk: .safe,
            explanation: "HTTP/Electron-кэш приложения Claude.",
            consequence: "Пересоздастся при следующем запуске Claude.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.arduino_staging",
            relativePath: "Library/Arduino15/staging",
            displayName: "Архивы установщика Arduino (staging)",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Скачанные архивы пакетов плат Arduino/ESP32; сами установленные SDK лежат в packages/.",
            consequence: "Установленные платы ESP32/Arduino не пострадают.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.xcode_derived",
            relativePath: "Library/Developer/Xcode/DerivedData",
            displayName: "Xcode DerivedData",
            category: "Xcode / Разработка",
            risk: .safe,
            explanation: "Промежуточные артефакты сборки и индексы Xcode.",
            consequence: "Следующая сборка проектов в Xcode займёт чуть больше времени.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.npm",
            relativePath: ".npm/_cacache",
            displayName: "Кэш пакетов npm",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Локальный кэш скачанных npm-архивов.",
            consequence: "Пакеты перекачаются при `npm install`.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.pip",
            relativePath: "Library/Caches/pip",
            displayName: "Кэш пакетов Python (pip)",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Закэшированные wheel-файлы Python.",
            consequence: "Перекачаются при следующей установке библиотек.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.swiftpm",
            relativePath: "Library/Caches/org.swift.swiftpm",
            displayName: "Кэш Swift Package Manager",
            category: "Xcode / Разработка",
            risk: .safe,
            explanation: "Кэш скачанных Swift-пакетов.",
            consequence: "Перекачается при `swift package resolve`.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.swiftlint",
            relativePath: "Library/Caches/SwiftLint",
            displayName: "Кэш SwiftLint",
            category: "Xcode / Разработка",
            risk: .safe,
            explanation: "Кэш проверок линтера SwiftLint.",
            consequence: "Пересоздастся при следующей проверке.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.next_swc",
            relativePath: "Library/Caches/next-swc",
            displayName: "Кэш компилятора Next.js SWC",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Закэшированные бинарники SWC для Next.js.",
            consequence: "Перекачаются при сборке Next.js.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.cocoapods",
            relativePath: "Library/Caches/CocoaPods",
            displayName: "Кэш CocoaPods",
            category: "Xcode / Разработка",
            risk: .safe,
            explanation: "Закэшированные поды CocoaPods.",
            consequence: "Перекачаются при `pod install`.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.yarn",
            relativePath: "Library/Caches/Yarn",
            displayName: "Кэш Yarn",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Локальный кэш пакетов Yarn.",
            consequence: "Перекачается при `yarn install`.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.go_build",
            relativePath: "Library/Caches/go-build",
            displayName: "Кэш компиляции Go",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Промежуточные объектные файлы компилятора Go.",
            consequence: "Пересоберутся при следующем `go build`.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.uv",
            relativePath: "Library/Caches/uv",
            displayName: "Кэш Python uv",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Кэш пакетов и wheel-файлов менеджера uv.",
            consequence: "Перекачается при следующей установке зависимостей.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.bun",
            relativePath: ".bun/install/cache",
            displayName: "Кэш пакетов Bun",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Глобальный кэш установленных пакетов Bun.",
            consequence: "Перекачается при `bun install`.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.pnpm",
            relativePath: "Library/pnpm/store",
            displayName: "Хранилище кэша pnpm",
            category: "Инструменты разработки",
            risk: .review,
            explanation: "Глобальный content-addressable store pnpm (использует APFS-клоны/хардлинки).",
            consequence: "После удаления `pnpm install` перекачает пакеты; проекты с хардлинками сохранят файлы."
        ),
        CleanupRule(
            id: "cache.coresimulator",
            relativePath: "Library/Developer/CoreSimulator/Caches",
            displayName: "Кэш CoreSimulator (Xcode)",
            category: "Xcode / Разработка",
            risk: .safe,
            explanation: "Временные dyld-кэши симуляторов iOS.",
            consequence: "Пересоздадутся автоматически при следующем запуске симулятора.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.jetbrains",
            relativePath: "Library/Caches/JetBrains",
            displayName: "Кэш IDE JetBrains",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Индексы и кэши IntelliJ / PyCharm / WebStorm.",
            consequence: "IDE переиндексирует проекты при следующем открытии.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.deno",
            relativePath: "Library/Caches/deno",
            displayName: "Кэш Deno",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Закэшированные модули и скомпилированные скрипты Deno.",
            consequence: "Перекачаются при следующем запуске.",
            preferDirectUnlink: true
        ),

        // --- Risk B: Heavy Dev/AI VMs, SDKs & Toolchains (Require User Review) ---
        CleanupRule(
            id: "dev.xcode_archives",
            relativePath: "Library/Developer/Xcode/Archives",
            displayName: "Архивы сборок Xcode (.xcarchive)",
            category: "Xcode / Разработка",
            risk: .review,
            explanation: "Старые релизные архивы приложений Xcode и dSYM-символы.",
            consequence: "Удалятся старые архивы сборок; проверьте, нужны ли dSYM для краш-репортов."
        ),
        CleanupRule(
            id: "dev.ollama_models",
            relativePath: ".ollama/models",
            displayName: "Локальные модели Ollama",
            category: "VM и AI-рантаймы",
            risk: .review,
            explanation: "Скачанные веса локальных LLM для Ollama.",
            consequence: "Модели придётся скачать повторно через `ollama pull`."
        ),
        CleanupRule(
            id: "dev.android_sdk",
            relativePath: "Library/Android/sdk",
            displayName: "Android SDK и эмуляторы",
            category: "Инструменты разработки",
            risk: .review,
            explanation: "Платформы, NDK и образы Android-эмуляторов.",
            consequence: "Удаляйте только если не разрабатываете под Android."
        ),
        CleanupRule(
            id: "dev.claude_vm",
            relativePath: "Library/Application Support/Claude/vm_bundles",
            displayName: "Виртуальная машина Claude Cowork",
            category: "VM и AI-рантаймы",
            risk: .review,
            explanation: "Образ виртуальной машины Claude Desktop / Cowork.",
            consequence: "Перекачается заново при запуске Cowork; временные файлы внутри VM удалятся."
        ),
        CleanupRule(
            id: "dev.xcode_device_support",
            relativePath: "Library/Developer/Xcode/iOS DeviceSupport",
            displayName: "Символы отладки iOS (Xcode DeviceSupport)",
            category: "Xcode / Разработка",
            risk: .review,
            explanation: "Символы отладки для подключавшихся iPhone/iPad.",
            consequence: "Xcode заново скачает их при следующем подключении iPhone для отладки."
        ),
        CleanupRule(
            id: "dev.codex_runtimes",
            relativePath: ".cache/codex-runtimes",
            displayName: "Рантаймы Codex",
            category: "VM и AI-рантаймы",
            risk: .review,
            explanation: "Закэшированные среды выполнения Codex.",
            consequence: "Перекачаются при повторном использовании."
        ),
        CleanupRule(
            id: "dev.gradle_caches",
            relativePath: ".gradle/caches",
            displayName: "Кэш Gradle",
            category: "Инструменты разработки",
            risk: .review,
            explanation: "Кэш зависимостей и сборок Gradle (Android/JVM).",
            consequence: "Зависимости перекачаются при следующей сборке Gradle."
        ),
        CleanupRule(
            id: "dev.cargo_registry",
            relativePath: ".cargo/registry/cache",
            displayName: "Кэш крейтов Rust (Cargo)",
            category: "Инструменты разработки",
            risk: .review,
            explanation: "Скачанные архивы крейтов Cargo.",
            consequence: "Перекачаются при следующей сборке Rust-проекта."
        ),
        CleanupRule(
            id: "dev.esp32_sdk",
            relativePath: "Library/Arduino15/packages/esp32",
            displayName: "SDK для ESP32 (Arduino)",
            category: "Инструменты разработки",
            risk: .review,
            explanation: "Установленный компилятор и SDK для микроконтроллеров ESP32.",
            consequence: "Если вы прошиваете ESP32 — оставьте; иначе можно удалить и переустановить позже."
        )
    ]
}
