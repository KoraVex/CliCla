import SwiftUI
import AppKit
import CliClaCore

struct FindingsListView: View {
    @Bindable var vm: CleanerViewModel
    let risk: RiskLevel
    @State private var searchText: String = ""

    var body: some View {
        let allItems = vm.findings(for: risk)
        let items = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? allItems
            : allItems.filter {
                $0.displayName.localizedCaseInsensitiveContains(searchText)
                || $0.path.localizedCaseInsensitiveContains(searchText)
                || $0.category.localizedCaseInsensitiveContains(searchText)
            }
        VStack(spacing: 0) {
            if items.isEmpty {
                ContentUnavailableView(
                    "Ничего не найдено",
                    systemImage: "checkmark.circle",
                    description: Text("В категории «\(risk.title)» нет объектов.")
                )
            } else {
                List {
                    ForEach(items) { item in
                        FindingRow(item: item) {
                            vm.toggleSelection(id: item.id)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .searchable(text: $searchText, prompt: "Фильтр по пути или названию...")
        .navigationTitle(risk.title)
        .toolbar {
            if risk == .safe {
                ToolbarItem {
                    Button("Выбрать все A") { vm.selectAllSafe() }
                }
            }
            ToolbarItem {
                Button("Снять выбор") { vm.clearSelections() }
            }
        }
    }
}

private struct FindingRow: View {
    let item: Finding
    let onToggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(item.isBlockedBySafety ? .gray : (item.isSelected ? Color.accentColor : .secondary))
            }
            .buttonStyle(.plain)
            .disabled(item.isBlockedBySafety)
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.displayName)
                        .font(.headline)
                    if item.source == .aiEstimate {
                        Text("AI-оценка")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.indigo.opacity(0.18), in: Capsule())
                            .foregroundStyle(.indigo)
                    }
                    if item.isBlockedBySafety {
                        Text("Заблокировано")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.red.opacity(0.18), in: Capsule())
                            .foregroundStyle(.red)
                    }
                }

                Text(item.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                Text(item.explanation)
                    .font(.subheadline)
                Text("Последствия: \(item.consequence)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(item.warnings, id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text(ByteFormat.string(item.estimatedBytes, approximate: item.isApproximateSize))
                    .font(.headline.monospacedDigit())
                Text(item.action.displayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                } label: {
                    Label("Finder", systemImage: "folder")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 6)
    }
}

struct GrayZoneView: View {
    @Bindable var vm: CleanerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Нераспознанные крупные папки (≥ 50 МБ)")
                        .font(.headline)
                    Text("AI-вердикты всегда ограничены Группой B (никогда не отмечаются автоматически).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    vm.showPayloadInspector = true
                } label: {
                    Label("Payload Inspector", systemImage: "eye")
                }
                .buttonStyle(.bordered)

                Button {
                    Task { await vm.runAIOnGrayZone() }
                } label: {
                    Label(vm.isAnalyzingAI ? "Анализирую..." : "Запустить AI-триаж", systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .disabled(vm.isAnalyzingAI || vm.report == nil || !vm.aiConfig.isEnabled)
            }
            .padding([.horizontal, .top], 16)

            if !vm.aiConfig.isEnabled {
                Text("AI-анализ выключен. Включите его в разделе «Настройки AI» (BYOK или локальный Ollama/LM Studio).")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
            }

            if let err = vm.errorBanner {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
            }

            if let nodes = vm.report?.grayZoneNodes, !nodes.isEmpty {
                List(nodes) { node in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(node.name).font(.headline)
                            Text(node.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        Spacer()
                        Text(ByteFormat.string(node.allocatedBytes, approximate: node.hasHardlinksDeduplicated))
                            .font(.headline.monospacedDigit())
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)])
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            } else {
                ContentUnavailableView(
                    "Серая зона пуста",
                    systemImage: "sparkles",
                    description: Text("Запустите сканирование диска, чтобы увидеть нераспознанные крупные папки.")
                )
            }
        }
        .navigationTitle("Серая зона")
    }
}
