import Foundation
import CliClaCore

public enum AppLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case ru = "ru"
    case en = "en"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .ru: return "Русский"
        case .en: return "English"
        }
    }
}

public enum L10n {
    public static func t(_ ru: String, _ en: String, lang: AppLanguage) -> String {
        lang == .ru ? ru : en
    }

    public static func riskTitle(_ risk: RiskLevel, lang: AppLanguage) -> String {
        switch risk {
        case .safe: return t("Группа A — Безопасно", "Group A — Safe", lang: lang)
        case .review: return t("Группа B — Проверить", "Group B — Review", lang: lang)
        case .personal: return t("Группа C — Личное / Код", "Group C — Personal / Code", lang: lang)
        }
    }

    public static func sectionTitle(_ section: SidebarSection, lang: AppLanguage) -> String {
        switch section {
        case .overview: return t("Обзор", "Overview", lang: lang)
        case .safe: return t("Группа A — Безопасно", "Group A — Safe", lang: lang)
        case .review: return t("Группа B — Проверить", "Group B — Review", lang: lang)
        case .personal: return t("Группа C — Личное", "Group C — Personal", lang: lang)
        case .grayZone: return t("Серая зона", "Gray Zone", lang: lang)
        case .spaceLens: return "Space Lens"
        case .largeFiles: return t("Крупные файлы", "Large & Old Files", lang: lang)
        case .duplicates: return t("Дубликаты", "Duplicates", lang: lang)
        case .projectArtifacts: return t("Сборки проектов", "Project Builds", lang: lang)
        case .aiModels: return t("AI-модели", "AI Models", lang: lang)
        case .vmImages: return t("Виртуальные машины", "Virtual Machines", lang: lang)
        case .uninstaller: return t("Деинсталлятор", "Uninstaller", lang: lang)
        case .launchAgents: return t("Автозагрузка", "Launch Agents", lang: lang)
        case .monitor: return t("Монитор роста", "Growth Monitor", lang: lang)
        case .auditLog: return t("Журнал", "Audit Log", lang: lang)
        case .settings: return t("Настройки", "Settings", lang: lang)
        }
    }
}
