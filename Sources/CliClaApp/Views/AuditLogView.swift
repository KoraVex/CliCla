import SwiftUI
import CliClaCore

struct AuditLogView: View {
    @Bindable var vm: CleanerViewModel

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    var body: some View {
        VStack(spacing: 0) {
            NeoPageHeader(
                glyph: .ledger,
                title: t("Журнал операций", "Audit Log"),
                subtitle: t(
                    "Всё, что CliCla удаляла или проверяла в пробном режиме.",
                    "Everything CliCla has removed or checked in a test run."
                ),
                metric: vm.auditHistory.isEmpty ? nil : "\(vm.auditHistory.count)",
                accent: NeoTheme.cobalt
            )

            if vm.auditHistory.isEmpty {
                NeoEmptyState(
                    glyph: .ledger,
                    title: t("Журнал пуст", "Audit Log Is Empty"),
                    description: t(
                        "Здесь появятся все действия после первой очистки.",
                        "All actions will appear here after the first cleanup."
                    )
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(vm.auditHistory) { entry in
                            NeoRowCard(accentBar: entry.succeeded ? NeoTheme.phosphor : NeoTheme.crimson) {
                                HStack(alignment: .top, spacing: 10) {
                                    NeoIcon(
                                        glyph: entry.succeeded ? .check : .close,
                                        size: 13,
                                        color: entry.succeeded ? NeoTheme.phosphor : NeoTheme.crimson
                                    )
                                    .padding(.top, 2)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            NeoTag(
                                                text: entry.dryRun ? t("ПРОБНЫЙ", "TEST") : t("ОЧИСТКА", "CLEAN"),
                                                color: entry.dryRun ? NeoTheme.cobalt : NeoTheme.crimson,
                                                inverted: !entry.dryRun
                                            )
                                            Text(localized(entry.actionDescription))
                                                .font(NeoTheme.heading(12.5))
                                                .foregroundStyle(NeoTheme.ink)
                                        }
                                        Text(entry.path)
                                            .font(NeoTheme.micro(11))
                                            .foregroundStyle(NeoTheme.inkMuted)
                                            .lineLimit(1)
                                        if let delta = entry.observedDelta, delta.magnitude >= 1_000_000 {
                                            Text(t("Изменение свободного места ", "Free space change ") + ByteFormat.delta(delta))
                                                .font(NeoTheme.micro(11))
                                        }
                                        Text(entry.dryRun && entry.succeeded ? t("Пробный запуск, файл не тронут.", "Trial run, the file was not touched.") : localized(entry.message))
                                            .font(NeoTheme.body(11.5, weight: .regular))
                                            .foregroundStyle(NeoTheme.inkMuted)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(ByteFormat.string(entry.estimatedBytes))
                                            .font(NeoTheme.heading(13).monospacedDigit())
                                            .foregroundStyle(NeoTheme.ink)
                                        Text(entry.timestamp.formatted(.dateTime.locale(vm.language.locale).day().month().year().hour().minute()))
                                            .font(NeoTheme.micro(10))
                                            .foregroundStyle(NeoTheme.inkMuted)
                                    }
                                }
                            }
                        }
                    }
                    .padding(18)
                }
            }
        }
        .task { await vm.loadHistory() }
    }

    /// The log stores Russian text. System error details stay as written.
    private func localized(_ text: String) -> String { L10n.core(text, lang: vm.language) }
}
