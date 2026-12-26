import Foundation
import CliClaCore

public enum AppLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case ru = "ru"
    case en = "en"

    /// Used until the person picks a language in Settings.
    static var system: AppLanguage { preferred(Locale.preferredLanguages) }
    static func preferred(_ languages: [String]) -> AppLanguage {
        languages.lazy.compactMap { AppLanguage(rawValue: String($0.prefix(2))) }.first ?? .en
    }

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .ru: return "Русский"
        case .en: return "English"
        }
    }

    public var locale: Locale {
        Locale(identifier: self == .ru ? "ru_RU" : "en_US")
    }
}

public enum L10n {
    public static func t(_ ru: String, _ en: String, lang: AppLanguage) -> String {
        lang == .ru ? ru : en
    }

    public static func riskTitle(_ risk: RiskLevel, lang: AppLanguage) -> String {
        switch risk {
        case .safe: return t("Безопасно удалить", "Safe to Remove", lang: lang)
        case .review: return t("Проверьте перед удалением", "Review Before Removing", lang: lang)
        case .personal: return t("Личное и проекты", "Personal & Projects", lang: lang)
        }
    }

    public static func groupTitle(_ group: WorkspaceGroup, lang: AppLanguage) -> String {
        switch group {
        case .home: return t("Обзор", "Overview", lang: lang)
        case .audit: return t("Очистка", "Cleanup", lang: lang)
        case .storage: return t("Файлы", "Files", lang: lang)
        case .system: return t("Система", "System", lang: lang)
        }
    }

    public static func sectionTitle(_ section: AppSection, lang: AppLanguage) -> String {
        switch section {
        case .overview: return t("Обзор", "Overview", lang: lang)
        case .safe: return t("Безопасно", "Safe", lang: lang)
        case .review: return t("На проверку", "Review", lang: lang)
        case .personal: return t("Личное", "Personal", lang: lang)
        case .grayZone: return t("Не распознано", "Unrecognized", lang: lang)
        case .spaceLens: return t("Карта папок", "Folder Map", lang: lang)
        case .largeFiles: return t("Крупные файлы", "Large Files", lang: lang)
        case .duplicates: return t("Дубликаты", "Duplicates", lang: lang)
        case .projectArtifacts: return t("Файлы проектов", "Project Files", lang: lang)
        case .aiModels: return t("ИИ-модели", "AI Models", lang: lang)
        case .vmImages: return t("Виртуальные машины", "Virtual Machines", lang: lang)
        case .uninstaller: return t("Удаление программ", "Uninstaller", lang: lang)
        case .launchAgents: return t("Автозагрузка", "Startup Items", lang: lang)
        case .monitor: return t("Контроль места", "Space Monitor", lang: lang)
        case .auditLog: return t("Журнал", "Audit Log", lang: lang)
        case .settings: return t("Настройки", "Settings", lang: lang)
        }
    }

    public static func artifactKind(_ kind: String, lang: AppLanguage) -> String {
        guard lang == .ru else { return kind }
        switch kind {
        case "Application Support": return "Данные программы"
        case "App Folder": return "Папка программы"
        case "Caches": return "Кэш"
        case "Preferences": return "Настройки"
        case "Containers": return "Контейнер"
        case "Group Containers": return "Общие данные"
        case "HTTPStorages": return "HTTP-кэш"
        case "WebKit": return "Данные WebKit"
        case "Saved State": return "Состояние окон"
        case "Logs": return "Логи"
        case "LaunchAgent": return "Автозагрузка"
        case "LaunchDaemon": return "Системная служба"
        case "Privileged Helper": return "Системный помощник"
        case "Application Scripts": return "Скрипты программы"
        case "Cookies": return "Файлы cookie"
        default: return kind
        }
    }

    public static func actionName(_ action: ActionKind, lang: AppLanguage) -> String {
        switch action {
        case .moveToTrash:
            return t("В Корзину", "Move to Trash", lang: lang)
        case .directUnlink:
            return t("Удалить навсегда", "Delete Permanently", lang: lang)
        case .nativeCommand(_, _, let display):
            return t("Команда: \(display)", "Command: \(display)", lang: lang)
        case .launchdBootoutAndTrash(let label, _):
            return t("Выгрузить \(label) и в Корзину", "Unload \(label) & Trash", lang: lang)
        }
    }
}

extension L10n {
    /// Core texts are written in Russian. User-written and AI-written text has no translation and stays as is.
    static func core(_ text: String, lang: AppLanguage) -> String {
        lang == .ru ? text : EnglishText.translate(text)
    }
}

extension Finding {
    /// An item named after its own file keeps that name in every language.
    func title(_ lang: AppLanguage) -> String {
        displayName == (path as NSString).lastPathComponent ? displayName : L10n.core(displayName, lang: lang)
    }

    /// Looks through the Russian and English names regardless of the interface language.
    func matches(_ query: String) -> Bool {
        ([path] + AppLanguage.allCases.flatMap { [title($0), L10n.core(category, lang: $0)] })
            .contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
