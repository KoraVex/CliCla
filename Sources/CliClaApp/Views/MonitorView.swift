import SwiftUI
import AppKit
import CliClaCore

struct MonitorView: View {
    @Bindable var vm: CleanerViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Фоновый страж (statfs-дельта)")
                            .font(.title2.bold())
                        Text("Проверяет свободное место раз в \(vm.monitorSettings.intervalMinutes) мин (~0% CPU, без FSEvents-шторма). Дифф-скан запускается только при просадке места.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await vm.runGrowthDiffNow() }
                    } label: {
                        Label(vm.isCheckingGrowth ? "Проверяю..." : "Проверить рост сейчас", systemImage: "chart.line.uptrend.xyaxis")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isCheckingGrowth)
                }

                GroupBox("Параметры мониторинга") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Включить фоновый мониторинг в Menu Bar", isOn: $vm.monitorSettings.isEnabled)
                        Stepper("Интервал проверки: каждые \(vm.monitorSettings.intervalMinutes) мин", value: $vm.monitorSettings.intervalMinutes, in: 5...120, step: 5)
                        Stepper("Порог просадки для дифф-скана: \(vm.monitorSettings.dropThresholdMB) МБ", value: $vm.monitorSettings.dropThresholdMB, in: 250...10000, step: 250)
                        Stepper("Предупреждать, если свободно меньше: \(vm.monitorSettings.lowSpaceWarningGB) ГБ", value: $vm.monitorSettings.lowSpaceWarningGB, in: 5...100, step: 5)
                    }
                    .padding(6)
                }

                GroupBox("Растущие папки (относительно прошлого SQLite-снимка)") {
                    if vm.recentGrowthDeltas.isEmpty {
                        Text("Значимого роста папок (≥ 10 МБ) с прошлого сканирования пока не зафиксировано.")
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
                                        Text("всего \(ByteFormat.string(delta.currentBytes))")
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
                    GroupBox("Последние уведомления стража") {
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
        .navigationTitle("Монитор роста")
    }
}
