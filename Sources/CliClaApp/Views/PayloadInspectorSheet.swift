import SwiftUI
import CliClaCore

struct PayloadInspectorSheet: View {
    let payload: SanitizedPayload?
    var language: AppLanguage = .ru
    @Environment(\.dismiss) private var dismiss

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(t("Что увидит ИИ", "What AI sees"))
                        .font(NeoTheme.display(15))
                        .foregroundStyle(NeoTheme.ink)
                    if let payload {
                        Text(t(
                            "Папок: \(payload.items.count) · не отправляется: \(payload.blockedPathsCount) · скрыто личных данных: \(payload.redactedSegmentsCount)",
                            "Folders: \(payload.items.count) · not sent: \(payload.blockedPathsCount) · personal details hidden: \(payload.redactedSegmentsCount)"
                        ))
                        .font(NeoTheme.micro(10.5).monospacedDigit())
                        .foregroundStyle(NeoTheme.inkMuted)
                    }
                }
                Spacer()
                NeoButton(title: t("Закрыть", "Close"), icon: .close, variant: .secondary, compact: true) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            Text(t(
                "Ровно этот текст получит ИИ, если вы запустите анализ. Личные данные в нём скрыты.",
                "AI receives exactly this text if you run the analysis. Personal details are hidden."
            ))
            .font(NeoTheme.body(11.5, weight: .regular))
            .foregroundStyle(NeoTheme.inkMuted)

            ScrollView {
                Text(payload?.exactJSONString ?? "[]")
                    .font(NeoTheme.micro(11))
                    .foregroundStyle(NeoTheme.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(NeoTheme.surfaceInset)
            .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2))
        }
        .padding(20)
        .frame(minWidth: 660, minHeight: 480)
        .neoSheet()
    }
}
