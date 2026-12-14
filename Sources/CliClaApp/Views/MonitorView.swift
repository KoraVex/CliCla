import SwiftUI
import AppKit
import CliClaCore

struct MonitorView: View {
    @Bindable var vm: CleanerViewModel

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t("Фоновый страж (statfs-дельта)", "Background Guard (statfs delta)"))
                            .font(.title2.bold())
                        Text(t(
                            "Проверяет свободное место раз в \(vm.monitorSettings.intervalMinutes) мин (~0% CPU, без FSEvents-шторма). Дифф-скан запускается только при просадке места.",
                            "Checks free space every \(vm.monitorSettings.intervalMinutes) min (~0% CPU, no FSEvents storm). Diff scan runs only when free space drops."
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await vm.runGrowthDiffNow() }
                    } label: {
                        Label(
                            vm.isCheckingGrowth ? t("Проверяю...", "Checking...") : t("Проверить рост сейчас", "Check Growth Now"),
                            systemImage: "chart.line.uptrend.xyaxis"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isCheckingGrowth)
                }

                GroupBox(t("Параметры мониторинга", "Monitoring Settings")) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(t("Включить фоновый мониторинг в Menu Bar", "Enable background monitoring in Menu Bar"), isOn: $vm.monitorSettings.isEnabled)
                        Stepper(
                            t("Интервал проверки: каждые \(vm.monitorSettings.intervalMinutes) мин", "Check interval: every \(vm.monitorSettings.intervalMinutes) min"),
                            value: $vm.monitorSettings.intervalMinutes, in: 5...120, step: 5
                        )
                        Stepper(
                            t("Порог просадки для дифф-скана: \(vm.monitorSettings.dropThresholdMB) МБ", "Drop threshold for diff scan: \(vm.monitorSettings.dropThresholdMB) MB"),
                            value: $vm.monitorSettings.dropThresholdMB, in: 250...10000, step: 250
                        )
                        Stepper(
                            t("Предупреждать, если свободно меньше: \(vm.monitorSettings.lowSpaceWarningGB) ГБ", "Warn when free space is below: \(vm.monitorSettings.lowSpaceWarningGB) GB"),
                            value: $vm.monitorSettings.lowSpaceWarningGB, in: 5...100, step: 5
                        )
                    }
                    .padding(6)
                }

                GroupBox(t("Растущие папки (относительно прошлого SQLite-снимка)", "Growing Folders (vs. previous SQLite snapshot)")) {
                    if vm.recentGrowthDeltas.isEmpty {
                        Text(t(
                            "Значимого роста папок (≥ 10 МБ) с прошлого сканирования пока не зафиксировано.",
                            "No significant folder growth (≥ 10 MB) detected since the last scan."
                        ))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(vm.recentGrowthDeltas.prefix(15)) { delta in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(delta.name).font(.headline)
                                        Text(delta.path)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text("+\(ByteFormat.string(delta.deltaBytes))")
                                            .font(.headline.monospacedDigit())
                                            .foregroundStyle(.orange)
                                        Text("\(t("всего", "total")) \(ByteFormat.string(delta.currentBytes))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Button {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: delta.path)])
                                    } label: {
                                        Image(systemName: "folder")
                                    }
                                    .buttonStyle(.borderless)
                                }
                                Divider()
                            }
                        }
                        .padding(6)
                    }
                }

                if !vm.monitorAlerts.isEmpty {
                    GroupBox(t("Последние уведомления стража", "Recent Guard Alerts")) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(vm.monitorAlerts) { alert in
                                HStack {
                                    Image(systemName: "bell.badge.fill")
                                        .foregroundStyle(.orange)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(alert.summary).font(.subheadline)
                                        Text(alert.timestamp, style: .relative)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .padding(6)
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle(t("Монитор роста", "Growth Monitor"))
    }
}
