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
    public static func loadRules(customJSONPath: String? = nil, cacheScan: Bool = false) -> [CleanupRule] {
        if let customJSONPath,
           let data = FileManager.default.contents(atPath: customJSONPath),
           let decoded = try? JSONDecoder().decode([CleanupRule].self, from: data),
           !decoded.isEmpty {
            return constrained(decoded, cacheScan: cacheScan)
        }

        let defaultOverride = "\(NSHomeDirectory())/Library/Application Support/CliCla/rules.json"
        if let data = FileManager.default.contents(atPath: defaultOverride),
           let decoded = try? JSONDecoder().decode([CleanupRule].self, from: data),
           !decoded.isEmpty {
            return constrained(decoded, cacheScan: cacheScan)
        }

        return builtInRules
    }

    /// Texts shipped by older versions that turned out to be wrong. An exported file still holds them.
    static let retiredConsequences: Set<String> = [
        "Автоматически перекачаются при следующем запуске Puppeteer.",
        "Перекачаются командой `playwright install` при необходимости.",
        "Удаляйте только если есть актуальный бэкап в iCloud или на внешнем диске."
    ]

    /// Legacy exports contain a complete snapshot. Keep custom thresholds and text,
    /// but never silently add new automatic actions or weaken shipped protections.
    static func constrained(_ rules: [CleanupRule], cacheScan: Bool = false) -> [CleanupRule] {
        let defaults = Dictionary(uniqueKeysWithValues: builtInRules.map { ($0.relativePath, $0) })
        var seen = Set<String>()
        var result: [CleanupRule] = []
        for rule in rules {
            let path = rule.relativePath
            guard !path.isEmpty, !path.utf8.contains(0),
                  !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: {
                      $0.isEmpty || $0 == "." || $0 == ".."
                  }), seen.insert(path).inserted else { continue }
            let original = defaults[path]
            result.append(CleanupRule(
                id: rule.id, relativePath: path, displayName: rule.displayName, category: rule.category,
                risk: max(rule.risk, original?.risk ?? .review), explanation: rule.explanation,
                consequence: retiredConsequences.contains(rule.consequence) ? original?.consequence ?? rule.consequence : rule.consequence,
                preferDirectUnlink: rule.preferDirectUnlink && original?.preferDirectUnlink == true,
                minBytes: max(0, rule.minBytes)))
        }
        result += builtInRules.filter { $0.risk != .safe && !seen.contains($0.relativePath) }
        for rule in CacheCatalog.rules where rule.risk == .safe && !seen.contains(rule.relativePath) {
            result.append(cacheScan ? rule : CacheCatalog.manual(rule))
        }
        return result
    }

    public static let builtInRules: [CleanupRule] = [
        CleanupRule(
            id: "cache.npx", relativePath: ".npm/_npx", displayName: "Временные пакеты npx",
            category: "Инструменты разработки", risk: .review,
            explanation: "Зависимости команд npx. Проверьте незавершённые задачи и доступность пакетов.",
            consequence: "Потребуется повторная загрузка. Локальные изменения могут быть утрачены."
        ),
        // --- Risk A: 100% Regenerable Dev & AI Caches ---
        CleanupRule(
            id: "cache.puppeteer",
            relativePath: ".cache/puppeteer",
            displayName: "Кэш браузеров Puppeteer",
            category: "AI и Dev кэши",
            risk: .review,
            explanation: "Скачанные бинарники Chromium для Puppeteer.",
            consequence: "Скрипты на Puppeteer не запустятся до команды `npx puppeteer browsers install`."
        ),
        CleanupRule(
            id: "cache.playwright",
            relativePath: "Library/Caches/ms-playwright",
            displayName: "Кэш браузеров Playwright",
            category: "AI и Dev кэши",
            risk: .review,
            explanation: "Скачанные браузеры Chromium/WebKit/Firefox для Playwright.",
            consequence: "Тесты не запустятся до команды `npx playwright install`."
        ),
        CleanupRule(
            id: "cache.huggingface",
            relativePath: ".cache/huggingface",
            displayName: "Кэш моделей HuggingFace",
            category: "AI и Dev кэши",
            risk: .personal,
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
            risk: .personal,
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
            risk: .personal,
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
            risk: .personal,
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
            risk: .personal,
            explanation: "Установленный компилятор и SDK для микроконтроллеров ESP32.",
            consequence: "Если вы прошиваете ESP32 — оставьте; иначе можно удалить и переустановить позже."
        ),

        // --- Browser, System Logs, App & Extended Dev/AI Caches (v1.6.0 Parity) ---
        CleanupRule(
            id: "cache.chrome",
            relativePath: "Library/Caches/Google/Chrome",
            displayName: "Кэш Google Chrome",
            category: "Кэши браузеров",
            risk: .safe,
            explanation: "Временные веб-ресурсы, изображения и медиа-кэш браузера Chrome.",
            consequence: "Вкладки, пароли и куки не пострадают; страницы перекэшируются при открытии.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.arc",
            relativePath: "Library/Caches/company.thebrowser.Browser",
            displayName: "Кэш браузера Arc",
            category: "Кэши браузеров",
            risk: .safe,
            explanation: "HTTP и медиа-кэш браузера Arc.",
            consequence: "Пространства, вкладки и сессии сохранятся.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.brave",
            relativePath: "Library/Caches/BraveSoftware/Brave-Browser",
            displayName: "Кэш Brave Browser",
            category: "Кэши браузеров",
            risk: .safe,
            explanation: "Временные файлы и кэш веб-страниц Brave.",
            consequence: "Закладки, куки и настройки останутся нетронутыми.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.firefox",
            relativePath: "Library/Caches/Firefox",
            displayName: "Кэш Mozilla Firefox",
            category: "Кэши браузеров",
            risk: .safe,
            explanation: "Дисковый кэш веб-страниц Firefox.",
            consequence: "Профиль, пароли и вкладки не затрагиваются.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.edge",
            relativePath: "Library/Caches/Microsoft Edge",
            displayName: "Кэш Microsoft Edge",
            category: "Кэши браузеров",
            risk: .safe,
            explanation: "Дисковый веб-кэш браузера Microsoft Edge.",
            consequence: "Сессии и пароли сохраняются.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.spotify",
            relativePath: "Library/Caches/com.spotify.client",
            displayName: "Медиа-кэш Spotify",
            category: "Кэши приложений",
            risk: .safe,
            explanation: "Закэшированные треки и обложки Spotify.",
            consequence: "Треки будут подгружаться потоково заново.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.vscode_cacheddata",
            relativePath: "Library/Application Support/Code/CachedData",
            displayName: "Кэш байткода VS Code",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Кэш V8-компиляции старых версий VS Code.",
            consequence: "Пересоздастся при следующем запуске VS Code.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.xcode_previews",
            relativePath: "Library/Developer/Xcode/UserData/Previews",
            displayName: "Кэш SwiftUI Previews (Xcode)",
            category: "Xcode / Разработка",
            risk: .safe,
            explanation: "Временные симуляторы и артефакты холста SwiftUI Previews.",
            consequence: "Xcode пересоздаст превью при следующем открытии Canvas.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "logs.diagnostic_reports",
            relativePath: "Library/Logs/DiagnosticReports",
            displayName: "Отчёты о сбоях (DiagnosticReports)",
            category: "Системные логи",
            risk: .safe,
            explanation: "Старые краш-логи и диагностические дампы macOS.",
            consequence: "Работа приложений не пострадает.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "logs.user_library",
            relativePath: "Library/Logs",
            displayName: "Пользовательские логи (~/Library/Logs)",
            category: "Системные логи",
            risk: .review,
            explanation: "Журналы работы установленных приложений и сервисов.",
            consequence: "Старые логи уйдут в Корзину; активные сервисы создадут новые файлы."
        ),
        CleanupRule(
            id: "cache.maven",
            relativePath: ".m2/repository",
            displayName: "Репозиторий кэша Maven (.m2)",
            category: "Инструменты разработки",
            risk: .review,
            explanation: "Локальный кэш JAR-зависимостей Apache Maven.",
            consequence: "Зависимости скачаются повторно при следующей сборке Maven."
        ),
        CleanupRule(
            id: "cache.pub_flutter",
            relativePath: ".pub-cache",
            displayName: "Кэш пакетов Dart / Flutter (.pub-cache)",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Скачанные пакеты pub.dev для Dart и Flutter.",
            consequence: "Перекачаются командой `flutter pub get`.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.composer",
            relativePath: "Library/Caches/composer",
            displayName: "Кэш пакетов PHP Composer",
            category: "Инструменты разработки",
            risk: .safe,
            explanation: "Скачанные архивы пакетов Composer.",
            consequence: "Перекачаются при `composer install`.",
            preferDirectUnlink: true
        ),
        CleanupRule(
            id: "cache.nuget",
            relativePath: ".nuget/packages",
            displayName: "Кэш пакетов .NET NuGet",
            category: "Инструменты разработки",
            risk: .review,
            explanation: "Глобальный кэш пакетов NuGet для .NET / C#.",
            consequence: "Восстановится при `dotnet restore`."
        ),
        CleanupRule(
            id: "dev.lmstudio_models",
            relativePath: ".lmstudio/models",
            displayName: "Локальные модели LM Studio",
            category: "VM и AI-рантаймы",
            risk: .review,
            explanation: "Скачанные GGUF/MLX веса локальных LLM для LM Studio.",
            consequence: "Модели придётся скачать заново внутри LM Studio."
        ),
        CleanupRule(
            id: "backup.ios_mobilesync",
            relativePath: "Library/Application Support/MobileSync/Backup",
            displayName: "Локальные резервные копии iPhone/iPad",
            category: "Резервные копии",
            risk: .personal,
            explanation: "Полные локальные бэкапы iOS-устройств через Finder/iTunes.",
            consequence: "Управляйте резервными копиями через Finder."
        )
    ] + CacheCatalog.rules
}
