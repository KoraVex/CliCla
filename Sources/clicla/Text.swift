import CliClaCore
import Foundation

/// The language of the terminal output: `--lang`, then CLICLA_LANG, then the language of macOS.
enum CLIText {
    private static let isEnglish: Bool = {
        let args = CommandLine.arguments
        var wanted = ProcessInfo.processInfo.environment["CLICLA_LANG"].map { [$0] } ?? []
        if let flag = args.firstIndex(of: "--lang"), flag + 1 < args.count { wanted.insert(args[flag + 1], at: 0) }
        let known = (wanted + Locale.preferredLanguages).lazy.map { $0.prefix(2).lowercased() }.first { ["ru", "en"].contains($0) }
        return known != "ru"
    }()

    static func start() { ByteFormat.useEnglishUnits(isEnglish) }

    /// Arguments without the language flag, so commands never mistake its value for their own.
    static func arguments() -> [String] {
        var args = Array(CommandLine.arguments.dropFirst())
        if let flag = args.firstIndex(of: "--lang") { args.removeSubrange(flag..<min(flag + 2, args.count)) }
        return args
    }

    static func t(_ ru: String, _ en: String) -> String { isEnglish ? en : ru }
    /// Rules and results come from the core in Russian.
    static func core(_ text: String) -> String { isEnglish ? EnglishText.translate(text) : text }

    static func risk(_ risk: RiskLevel) -> String {
        switch risk {
        case .safe: t("Безопасно удалить", "Safe to remove")
        case .review: t("Проверьте перед удалением", "Review before removing")
        case .personal: t("Личное и проекты, удаление закрыто", "Personal and projects, removal blocked")
        }
    }

    static func size(_ bytes: Int64, approximate: Bool = false) -> String {
        ByteFormat.string(bytes, approximate: approximate).padding(toLength: 10, withPad: " ", startingAt: 0)
    }
}
