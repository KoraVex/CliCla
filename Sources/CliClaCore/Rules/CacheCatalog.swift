import Foundation
import AppKit

/// Only known disposable leaves. Never infer safety from a directory name alone.
enum CacheCatalog {
    static let safari = "Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari/WebKitCache"

    static func browserReady(_ path: String) -> Bool {
        guard isDirectory(path), let entries = try? FileManager.default.contentsOfDirectory(atPath: path),
              !entries.isEmpty, NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty
        else { return false }
        return entries.allSatisfy { version in
            guard version.wholeMatch(of: /Version [0-9]+/) != nil else { return false }
            let folder = path + "/" + version
            guard isDirectory(folder), let names = try? FileManager.default.contentsOfDirectory(atPath: folder),
                  names.contains("salt"), Set(names).isSubset(of: ["Records", "Blobs", "salt"]),
                  names.filter({ $0 != "salt" }).allSatisfy({ isDirectory(folder + "/" + $0) }) else { return false }
            var st = stat()
            return lstat(folder + "/salt", &st) == 0 && st.st_mode & S_IFMT == S_IFREG
        }
    }

    static let rules: [CleanupRule] = {
        var items: [CleanupRule] = []
        func add(_ path: String, _ name: String, _ explanation: String,
                 risk: RiskLevel = .safe, consequence: String = "Кэш создастся заново. Первый запуск может занять больше времени.") {
            items.append(CleanupRule(id: "leaf." + path, relativePath: path, displayName: name,
                category: "Кэши приложений", risk: risk, explanation: explanation,
                consequence: consequence, minBytes: 256 * 1024))
        }
        add(safari, "Safari · WebKit", "Только сетевые ресурсы. История, вкладки, пароли и данные сайтов остаются на месте.",
            risk: .review, consequence: "Закройте Safari. При следующем открытии сайты загрузят ресурсы заново.")
        for (owner, label) in [("com.google.GeminiMacOS", "Gemini"), ("com.apple.TV", "Apple TV"),
                               ("com.apple.amsengagementd", "Apple Media Services"),
                               ("com.apple.dt.Xcode", "Xcode"), ("com.apple.dt.xcodebuild", "xcodebuild")] {
            add("Library/Caches/" + owner + "/fsCachedData", label + " · сеть",
                "Файловая часть сетевого кэша. Базы и настройки не затрагиваются.",
                risk: .review, consequence: "Закройте приложение. Ресурсы загрузятся повторно.")
        }
        for (owner, label) in [("com.apple.intelligenceflow.intelligenceflowd", "Apple Intelligence"),
                               ("com.apple.icloudmailagent", "iCloud Mail"),
                               ("com.apple.campo", "macOS"), ("ocr", "OCR")] {
            add("Library/Caches/" + owner + "/com.apple.e5rt.e5bundlecache", label + " · E5RT",
                "Скомпилированные ресурсы локальных моделей. Не включает установленные модели.",
                risk: .review, consequence: "Повторная компиляция может потребовать времени и энергии.")
        }
        add(".npm/_logs", "npm · журналы", "Диагностика установки пакетов.", risk: .review,
            consequence: "Старые сведения об ошибках будут недоступны.")
        add("Library/Caches/com.google.GeminiMacOS/Logs", "Gemini · журналы", "Диагностические журналы приложения.",
            risk: .review, consequence: "Сохраните журналы, если разбираете ошибку.")
        let leaves = ["Cache", "Code Cache", "GPUCache", "GraphiteDawnCache", "DawnGraphiteCache", "DawnWebGPUCache"]
        for app in ["Codex", "Claude", "Code", "Cursor", "Discord", "Slack", "Notion", "Obsidian", "Figma", "Antigravity", "ChatGPT", "Postman", "Microsoft Teams", "Signal", "WhatsApp", "GitHub Desktop", "VSCodium", "Windsurf"] {
            for leaf in leaves {
                let info = leaf == "Cache" ? "Сетевой кэш. Для повторной загрузки потребуется интернет." :
                    leaf == "Code Cache" ? "Скомпилированные скрипты интерфейса." : "Кэш отрисовки и шейдеров."
                add("Library/Application Support/\(app)/\(leaf)", "\(app) · \(leaf)", info)
            }
        }
        for leaf in ["Cache", "Code Cache"] {
            add("Library/Caches/Codex/Default/" + leaf, "Codex · браузер · " + leaf,
                "Копии сетевых ресурсов и скриптов встроенного браузера. Профиль остаётся на месте.")
        }
        add("Library/Caches/node-gyp", "Node.js · node-gyp", "Заголовки для сборки нативных модулей.",
            consequence: "Для следующей сборки может потребоваться интернет и доступ к нужной версии Node.js.")
        for app in ["Nukero", "VPNGuard"] {
            for leaf in ["build-tools", "third_party"] {
                add("Library/Caches/\(app)/\(leaf)", "\(app) · \(leaf)", "Инструменты или зависимости сборки. Проверьте происхождение и локальные правки.",
                    risk: .review, consequence: "Убедитесь, что зависимости можно восстановить, а сборки завершены.")
            }
        }
        add("Library/Caches/com.google.GeminiMacOS/Updates", "Gemini · обновления",
            "Пакеты установщика и служебные данные обновления.", risk: .personal,
            consequence: "Завершите обновление в Gemini. Автоматическая очистка недоступна.")
        for (id, name) in [("com.apple.games", "Игры"), ("com.apple.itunescloudd", "Медиатека iCloud")] {
            add("Library/Caches/" + id + "/fsCachedData", name + " · сеть",
                "Файловый кэш сетевых ресурсов приложения.", risk: .review,
                consequence: "Может потребоваться повторное скачивание.")
        }
        for (dir, name) in [("com.anthropic.claudefordesktop.ShipIt", "Claude"), ("com.google.antigravity", "Antigravity")] {
            add("Library/Caches/" + dir, name + " · обновления", "Здесь могут находиться подготовленные пакеты и состояние установки.",
                risk: .personal, consequence: "Завершите обновление в самом приложении.")
        }
        add("Library/Application Support/AnkiProgramFiles/Cache", "Anki · пакеты uv",
            "Архивы Python для установки Anki. Данные колод не входят в этот путь.", risk: .review,
            consequence: "Проверьте доступность пакетов и завершите обновление Anki.")
        add("Library/Caches/com.apple.helpd/Generated", "Справка macOS · индекс",
            "Сгенерированный индекс справки приложений.", risk: .review,
            consequence: "Справка может временно работать медленнее.")
        add("Library/Caches/com.apple.helpd/fsCachedData", "Справка macOS · ресурсы",
            "Локальные ресурсы справки.", risk: .review, consequence: "Может потребоваться сеть.")
        add("Library/Caches/GeoServices/Resources", "Карты · ресурсы",
            "Здесь могут быть данные для работы без сети.", risk: .personal,
            consequence: "Управляйте офлайн-картами в приложении Карты.")
        return items
    }()

    static func telegramMedia(home: String) -> [CleanupRule] {
        let root = "Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/appstore"
        let base = home + "/" + root
        guard isDirectory(base), let entries = try? FileManager.default.contentsOfDirectory(atPath: base) else { return [] }
        return entries.compactMap { name in
            guard name.hasPrefix("account-") else { return nil }
            let path = root + "/" + name + "/postbox/media"
            guard isDirectory(home + "/" + path) else { return nil }
            return CleanupRule(id: "telegram.media", relativePath: path, displayName: "Telegram · медиа",
                category: "Защищённые данные", risk: .personal,
                explanation: "Секретные чаты могут содержать единственную копию вложения.",
                consequence: "Проверьте содержимое в Telegram → Данные и память → Использование памяти.")
        }
    }

    // This is the only rule outside the home directory. Never accept its path from JSON.
    static func compilerCache() -> (CleanupRule, String)? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let count = confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count)
        guard count > 0, count <= buffer.count,
              let base = buffer.withUnsafeBufferPointer({ String(validatingCString: $0.baseAddress!) }),
              base.hasPrefix("/var/folders/") || base.hasPrefix("/private/var/folders/") else { return nil }
        let path = (base.hasPrefix("/var/") ? "/private" : "") + (base as NSString).appendingPathComponent("clang/ModuleCache")
        var st = stat()
        guard isDirectory(path), lstat(path, &st) == 0, st.st_uid == getuid() else { return nil }
        return (CleanupRule(id: "clang.modules", relativePath: "clang/ModuleCache",
            displayName: "Clang · ModuleCache", category: "Инструменты разработки", risk: .safe,
            explanation: "Скомпилированные модули Clang и Swift текущего пользователя.",
            consequence: "Следующая сборка заново скомпилирует модули."), path)
    }

    static func networkCaches(home: String) -> [CleanupRule] {
        let base = home + "/Library/Caches"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: base) else { return [] }
        return names.flatMap { name -> [CleanupRule] in
            let key = name.lowercased()
            guard key.wholeMatch(of: /[a-z][a-z0-9-]*(\.[a-z0-9_-]+)+/) != nil,
                  !key.hasPrefix("com.apple."), !key.hasPrefix("com.clicla."),
                  !["shipit", "updater", "sparkle"].contains(where: key.contains) else { return [] }
            return ["WebKit/NetworkCache", "fsCachedData"].compactMap { leaf in
                let path = "Library/Caches/\(name)/\(leaf)"
                guard isDirectory(home + "/" + path) else { return nil }
                let label = leaf == "fsCachedData" ? "HTTP" : "WebKit"
                return CleanupRule(id: "leaf." + path, relativePath: path, displayName: name + " · " + label,
                    category: "Кэши приложений", risk: .review, explanation: "Сетевой кэш \(label). Проверьте приложение и доступ к сети.",
                    consequence: "Может потребоваться повторная загрузка веб-ресурсов.", minBytes: 64 * 1024)
            }
        }
    }

    static func isDirectory(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR,
              let resolved = realpath(path, nil) else { return false }
        defer { free(resolved) }
        return String(cString: resolved) == path
    }

    static func manual(_ rule: CleanupRule) -> CleanupRule {
        CleanupRule(id: rule.id, relativePath: rule.relativePath, displayName: rule.displayName,
                    category: rule.category, risk: max(rule.risk, .review), explanation: rule.explanation,
                    consequence: rule.consequence, minBytes: rule.minBytes)
    }
}

extension CacheCatalog {
    /// Never treat version equality alone as proof that an updater finished.
    static func updateStatus(rule: CleanupRule, path: String) -> String? {
        switch rule.relativePath {
        case "Library/Caches/com.anthropic.claudefordesktop.ShipIt":
            let state = path + "/ShipItState.plist"
            var st = stat()
            guard lstat(state, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size < 65536,
                  let data = FileManager.default.contents(atPath: state),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let raw = dict["updateBundleURL"] as? String, let url = URL(string: raw),
                  url.isFileURL, url.path.hasPrefix(path + "/update."), url.lastPathComponent == "Claude.app",
                  isDirectory(url.path) else { return "Завершение установки Claude не подтверждено. Пакеты защищены." }
            return "Пакет Claude указан в текущем плане ShipIt. Его удаление может прервать установку."
        case "Library/Caches/com.google.antigravity":
            guard isDirectory(path + "/pending") else { return nil }
            return "Найден каталог ожидающего обновления Antigravity. Дождитесь завершения установки."
        default: return nil
        }
    }
}
