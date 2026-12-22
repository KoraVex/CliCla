import SwiftUI
import CliClaCore

struct AuditLogView: View {
    @Bindable var vm: CleanerViewModel
    @State private var showsRestorable = false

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

            HStack {
                NeoModes(labels: [t("Все действия", "All actions"),
                                  t("Можно вернуть", "Can be restored") + " (\(vm.trashRecords.count))"], second: $showsRestorable)
                Spacer()
            }
            .padding(.horizontal, 18).padding(.vertical, 10)

            if showsRestorable {
                restorable
            } else if vm.auditHistory.isEmpty {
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

    @ViewBuilder private var restorable: some View {
        if vm.trashRecords.isEmpty {
            NeoEmptyState(
                glyph: .trash,
                title: t("Возвращать нечего", "Nothing to Restore"),
                description: t("Здесь остаётся всё, что CliCla перенесла в Корзину, пока вы её не очистите.",
                               "Everything CliCla moved to the Trash stays here until you empty it.")
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(vm.trashRecords) { record in
                        let name = (record.path as NSString).lastPathComponent
                        NeoRowCard {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(name).font(NeoTheme.heading(13)).lineLimit(1)
                                    Text((record.path as NSString).abbreviatingWithTildeInPath)
                                        .font(NeoTheme.micro()).foregroundStyle(NeoTheme.inkMuted)
                                        .lineLimit(1).truncationMode(.middle).help(record.path)
                                    Text(record.date.formatted(.dateTime.locale(vm.language.locale).day().month().year().hour().minute()))
                                        .font(NeoTheme.micro()).foregroundStyle(NeoTheme.inkMuted)
                                }
                                Spacer()
                                Text(ByteFormat.string(record.bytes)).font(NeoTheme.heading(13).monospacedDigit())
                                NeoButton(title: t("Вернуть", "Restore"), compact: true, disabled: vm.isCleaning || vm.isScanning) {
                                    Task { await vm.restore(record) }
                                }
                                .accessibilityLabel(t("Вернуть ", "Restore ") + name)
                            }
                        }
                    }
                }
                .padding(18)
            }
        }
    }

    /// The log stores Russian text. System error details stay as written.
    private func localized(_ text: String) -> String { L10n.core(text, lang: vm.language) }
}
