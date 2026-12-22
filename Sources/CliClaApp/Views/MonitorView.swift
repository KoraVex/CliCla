import SwiftUI
import AppKit
import CliClaCore

struct MonitorView: View {
    @Bindable var vm: CleanerViewModel

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    var body: some View {
        VStack(spacing: 0) {
            NeoPageHeader(
                glyph: .pulse,
                title: t("Монитор роста", "Growth Monitor"),
                subtitle: t(
                    "Отслеживает, какие папки растут, когда на диске становится меньше места.",
                    "See which folders grow when free space drops."
                ),
                accent: NeoTheme.cobalt
            ) {
                NeoButton(
                    title: vm.isCheckingGrowth ? t("ПРОВЕРКА...", "CHECKING...") : t("ПРОВЕРИТЬ РОСТ", "CHECK GROWTH"),
                    icon: .pulse,
                    variant: .primary,
                    compact: true,
                    disabled: vm.isCheckingGrowth
                ) {
                    Task { await vm.runGrowthDiffNow() }
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    NeoPanel(title: t("ПАРАМЕТРЫ МОНИТОРИНГА", "MONITORING PARAMETERS"), accent: NeoTheme.cobalt, padding: 14) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(t("Следить за диском в фоне", "Background monitoring in Menu Bar"))
                                    .font(NeoTheme.body(12.5))
                                    .foregroundStyle(NeoTheme.ink)
                                Spacer()
                                NeoToggle(label: t("Фоновый мониторинг", "Background monitoring"), isOn: $vm.monitorSettings.isEnabled, onColor: NeoTheme.phosphor, offColor: NeoTheme.slate)
                            }

                            Rectangle().fill(NeoTheme.borderSubtle).frame(height: 1)

                            Stepper(
                                t("Интервал проверки: каждые \(vm.monitorSettings.intervalMinutes) мин", "Check interval: every \(vm.monitorSettings.intervalMinutes) min"),
                                value: $vm.monitorSettings.intervalMinutes, in: 5...120, step: 5
                            )
                            .font(NeoTheme.body(12).monospacedDigit())

                            Stepper(
                                t("Сравнить папки, если свободное место сократилось на \(vm.monitorSettings.dropThresholdMB) МБ", "Drop threshold for diff scan: \(vm.monitorSettings.dropThresholdMB) MB"),
                                value: $vm.monitorSettings.dropThresholdMB, in: 250...10000, step: 250
                            )
                            .font(NeoTheme.body(12).monospacedDigit())

                            Stepper(
                                t("Предупреждать, если свободно меньше: \(vm.monitorSettings.lowSpaceWarningGB) ГБ", "Warn when free space is below: \(vm.monitorSettings.lowSpaceWarningGB) GB"),
                                value: $vm.monitorSettings.lowSpaceWarningGB, in: 5...100, step: 5
                            )
                            .font(NeoTheme.body(12).monospacedDigit())
                        }
                    }

                    NeoPanel(
                        title: t("РАСТУЩИЕ ПАПКИ // СРАВНЕНИЕ", "GROWING FOLDERS // SQLITE DIFF"),
                        badge: "\(vm.recentGrowthDeltas.count)",
                        accent: NeoTheme.amber,
                        padding: 12
                    ) {
                        if vm.recentGrowthDeltas.isEmpty {
                            Text(t(
                                "Значимого роста папок (≥ 10 МБ) с прошлого сканирования не зафиксировано.",
                                "No significant folder growth (≥ 10 MB) detected since the last scan."
                            ))
                            .font(NeoTheme.body(12, weight: .regular))
                            .foregroundStyle(NeoTheme.inkMuted)
                            .padding(6)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(vm.recentGrowthDeltas.prefix(15)) { delta in
                                    NeoRowCard(accentBar: NeoTheme.amber) {
                                        HStack(spacing: 12) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(delta.name)
                                                    .font(NeoTheme.heading(13))
                                                    .foregroundStyle(NeoTheme.ink)
                                                Text(delta.path)
                                                    .font(NeoTheme.micro(11))
                                                    .foregroundStyle(NeoTheme.inkMuted)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            VStack(alignment: .trailing, spacing: 2) {
                                                Text("+\(ByteFormat.string(delta.deltaBytes))")
                                                    .font(NeoTheme.heading(13).monospacedDigit())
                                                    .foregroundStyle(NeoTheme.amber)
                                                Text("\(t("ВСЕГО", "TOTAL")) \(ByteFormat.string(delta.currentBytes))")
                                                    .font(NeoTheme.micro(10).monospacedDigit())
                                                    .foregroundStyle(NeoTheme.inkMuted)
                                            }
                                            NeoButton(title: "", icon: .folder, variant: .secondary, compact: true) {
                                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: delta.path)])
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if !vm.monitorAlerts.isEmpty {
                        NeoPanel(title: t("ПОСЛЕДНИЕ УВЕДОМЛЕНИЯ", "RECENT ALERTS"), badge: "\(vm.monitorAlerts.count)", accent: NeoTheme.amber, padding: 12) {
                            VStack(spacing: 6) {
                                ForEach(vm.monitorAlerts) { alert in
                                    NeoRowCard(accentBar: NeoTheme.amber) {
                                        HStack(alignment: .top, spacing: 10) {
                                            NeoIcon(glyph: .warning, size: 14, color: NeoTheme.amber)
                                                .padding(.top, 2)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(alert.summary)
                                                    .font(NeoTheme.body(12))
                                                    .foregroundStyle(NeoTheme.ink)
                                                Text(alert.timestamp, style: .relative)
                                                    .font(NeoTheme.micro(10))
                                                    .foregroundStyle(NeoTheme.inkMuted)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
    }
}
