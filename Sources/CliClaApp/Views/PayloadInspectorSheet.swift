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
                    Text(t("ИНСПЕКТОР ОТПРАВКИ // UTF-8 JSON", "PAYLOAD INSPECTOR // UTF-8 JSON"))
                        .font(NeoTheme.display(15))
                        .foregroundStyle(NeoTheme.ink)
                    if let payload {
                        Text(t(
                            "ЭЛЕМЕНТОВ: \(payload.items.count) · ЗАБЛОКИРОВАНО: \(payload.blockedPathsCount) · PII: \(payload.redactedSegmentsCount)",
                            "ITEMS: \(payload.items.count) · BLOCKED: \(payload.blockedPathsCount) · PII: \(payload.redactedSegmentsCount)"
                        ))
                        .font(NeoTheme.micro(10.5).monospacedDigit())
                        .foregroundStyle(NeoTheme.inkMuted)
                    }
                }
                Spacer()
                NeoButton(title: t("ЗАКРЫТЬ", "CLOSE"), icon: .close, variant: .secondary, compact: true) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            Text(t(
                "При запросе этот JSON передаётся без изменений как сообщение пользователя. При полном совпадении с кэшем данные остаются на Mac.",
                "This exact JSON is the user message. A complete cache hit skips the network request."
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
        .background(NeoTheme.surface)
    }
}
