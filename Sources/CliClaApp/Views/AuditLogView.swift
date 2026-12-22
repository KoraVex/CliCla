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
                    "Полная история Dry-Run проверок и реальных операций очистки.",
                    "Complete history of Dry-Run checks and real cleanup operations."
                ),
                metric: vm.auditHistory.isEmpty ? nil : "\(vm.auditHistory.count)",
                accent: NeoTheme.cobalt
            )

            if vm.auditHistory.isEmpty {
                NeoEmptyState(
                    glyph: .ledger,
                    title: t("Журнал пуст", "Audit Log Is Empty"),
                    description: t(
                        "После первого Dry-Run или очистки здесь появятся все выполненные действия.",
                        "All Dry-Run and cleanup operations will appear here after your first run."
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
                                                text: entry.dryRun ? t("ТЕСТ", "DRY-RUN") : t("ОЧИСТКА", "CLEAN"),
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
                                        if let delta = entry.observedDelta {
                                            Text(t("Изменение свободного места ", "Free space change ") + ByteFormat.delta(delta))
                                                .font(NeoTheme.micro(11))
                                        }
                                        Text(localized(entry.message))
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

    /// The log stores Russian text. Only fixed phrases are translated; details stay as written.
    private func localized(_ text: String) -> String {
        guard vm.language == .en else { return text }
        return [("[DRY-RUN] В Корзину", "[DRY-RUN] Move to Trash"), ("Перемещено в Корзину.", "Moved to Trash."),
                ("В Корзину", "Move to Trash"), ("Удалить напрямую", "Delete directly"), ("Команда:", "Command:")]
            .first { text.hasPrefix($0.0) }.map { $0.1 + text.dropFirst($0.0.count) } ?? text
    }
}
