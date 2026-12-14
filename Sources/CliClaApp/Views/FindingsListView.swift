import SwiftUI
import AppKit
import CliClaCore

struct FindingsListView: View {
    @Bindable var vm: CleanerViewModel
    let risk: RiskLevel
    @State private var searchText: String = ""

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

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
                    t("Ничего не найдено", "Nothing Found"),
                    systemImage: "checkmark.circle",
                    description: Text(t(
                        "В категории «\(L10n.riskTitle(risk, lang: vm.language))» нет объектов.",
                        "No items in \"\(L10n.riskTitle(risk, lang: vm.language))\"."
                    ))
                )
            } else {
                List {
                    ForEach(items) { item in
                        FindingRow(
                            item: item,
                            language: vm.language,
                            onToggle: { vm.toggleSelection(id: item.id) },
                            onIgnore: { vm.ignoreFinding(path: item.path) }
                        )
                    }
                }
                .listStyle(.inset)
            }
        }
        .searchable(text: $searchText, prompt: t("Фильтр по пути или названию...", "Filter by path or name..."))
        .navigationTitle(L10n.riskTitle(risk, lang: vm.language))
        .toolbar {
            if risk == .safe {
                ToolbarItem {
                    Button(t("Выбрать все A", "Select All Safe")) { vm.selectAllSafe() }
                }
            }
            ToolbarItem {
                Button(t("Снять выбор", "Clear Selection")) { vm.clearSelections() }
            }
        }
    }
}

private struct FindingRow: View {
    let item: Finding
    let language: AppLanguage
    let onToggle: () -> Void
    let onIgnore: () -> Void

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: language)
    }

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
                        Text(t("AI-оценка", "AI Estimate"))
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.indigo.opacity(0.18), in: Capsule())
                            .foregroundStyle(.indigo)
                    }
                    if item.isBlockedBySafety {
                        Text(t("Заблокировано", "Blocked"))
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
                Text("\(t("Последствия", "Consequence")): \(item.consequence)")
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
                HStack(spacing: 8) {
                    Button {
                        onIgnore()
                    } label: {
                        Label(t("Игнор", "Ignore"), systemImage: "eye.slash")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                    .help(t("Добавить в список исключений", "Add to Ignore List"))

                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                    } label: {
                        Label("Finder", systemImage: "folder")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

struct GrayZoneView: View {
    @Bindable var vm: CleanerViewModel

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Нераспознанные крупные папки (≥ 50 МБ)", "Unclassified Large Folders (≥ 50 MB)"))
                        .font(.headline)
                    Text(t(
                        "AI-вердикты всегда ограничены Группой B (никогда не отмечаются автоматически).",
                        "AI verdicts are always capped at Group B (never auto-selected)."
                    ))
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
                    Label(
                        vm.isAnalyzingAI ? t("Анализирую...", "Analyzing...") : t("Запустить AI-триаж", "Run AI Triage"),
                        systemImage: "sparkles"
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(vm.isAnalyzingAI || vm.report == nil || !vm.aiConfig.isEnabled)
            }
            .padding([.horizontal, .top], 16)

            if !vm.aiConfig.isEnabled {
                Text(t(
                    "AI-анализ выключен. Включите его в разделе «Настройки» (BYOK или локальный Ollama/LM Studio).",
                    "AI triage is disabled. Enable it in Settings (BYOK or local Ollama/LM Studio)."
                ))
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
                    t("Серая зона пуста", "Gray Zone Is Empty"),
                    systemImage: "sparkles",
                    description: Text(t(
                        "Запустите сканирование диска, чтобы увидеть нераспознанные крупные папки.",
                        "Run a disk scan to see unclassified large folders."
                    ))
                )
            }
        }
        .navigationTitle(t("Серая зона", "Gray Zone"))
    }
}
