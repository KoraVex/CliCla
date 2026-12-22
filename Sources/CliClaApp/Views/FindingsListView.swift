import SwiftUI
import AppKit
import CliClaCore

struct FindingsListView: View {
    @Bindable var vm: CleanerViewModel
    let risk: RiskLevel
    @State private var trashOnly = false
    @State private var searchText: String = ""

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    private var accentColor: Color {
        switch risk {
        case .safe: return NeoTheme.phosphor
        case .review: return NeoTheme.amber
        case .personal: return NeoTheme.slate
        }
    }

    private var glyph: NeoGlyph {
        switch risk {
        case .safe: return .shieldCheck
        case .review: return .warning
        case .personal: return .lock
        }
    }

    private var subtitle: String {
        switch risk {
        case .safe:
            return t("Кэши, логи и временные файлы — часть удаляется безвозвратно.", "Caches, logs, and temporary files — some are permanently deleted.")
        case .review:
            return t("Проверьте перед очисткой. Все AI-вердикты ограничены этим уровнем.", "Review before cleaning. All AI verdicts are capped at this level.")
        case .personal:
            return t("Личные папки и репозитории с несохранёнными изменениями. Защищены от удаления.", "Personal folders and repositories with unsaved changes. Protected from removal.")
        }
    }

    var body: some View {
        let allItems = vm.findings(for: risk)
        let matching = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? allItems
            : allItems.filter { $0.matches(searchText) }
        let items = trashOnly && risk != .personal ? matching.filter { $0.action == .moveToTrash && !$0.isBlockedBySafety } : matching
        let visible = Set(items.map(\.id))
        let hidden = vm.selectedFindings.filter { !visible.contains($0.id) }.count
        let totalBytes = items.reduce(Int64(0)) { $0 + $1.estimatedBytes }

        VStack(spacing: 0) {
            NeoPageHeader(
                glyph: glyph,
                title: L10n.riskTitle(risk, lang: vm.language),
                subtitle: subtitle,
                metric: items.isEmpty ? nil : "\(items.count) · \(ByteFormat.string(totalBytes, approximate: true))",
                accent: accentColor
            ) {
                if risk == .safe && !items.isEmpty {
                    NeoButton(title: t("Выбрать видимые", "Select visible"), variant: .secondary, compact: true) {
                        vm.selectAllSafe(visible: visible)
                    }
                }
                if !vm.selectedFindings.isEmpty {
                    NeoButton(title: t("Снять выбор", "Clear"), variant: .secondary, compact: true) {
                        vm.clearSelections()
                    }
                }
            }

            if !allItems.isEmpty {
                HStack {
                    if risk != .personal {
                        NeoModes(labels: [t("Все", "All"), t("Только в Корзину", "Trash only")], second: $trashOnly)
                    }
                    NeoSearchField(
                        text: $searchText,
                        placeholder: t("Фильтр по пути, категории или названию...", "Filter by path, category, or name...")
                    )
                    .frame(maxWidth: 420)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 4)
            }

            if hidden > 0 {
                Text(t("Вне списка выбрано ещё \(hidden). Подтверждение включает весь выбор.", "Also selected outside this list: \(hidden). Confirmation includes all selections."))
                    .font(NeoTheme.micro(11)).foregroundStyle(NeoTheme.amber)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
            }
            if items.isEmpty && vm.isScanning {
                NeoLoading(title: t("Идёт проверка", "Scanning…"))
            } else if items.isEmpty {
                NeoEmptyState(
                    glyph: glyph,
                    title: vm.report == nil ? t("Сначала проверьте диск", "Scan your disk first") : t("Объектов нет", "No Items Here"),
                    description: vm.report == nil ? t("Результаты появятся здесь после проверки.", "Results will appear here after scanning.") : t(
                        "В категории «\(L10n.riskTitle(risk, lang: vm.language))» ничего не найдено.",
                        "Nothing found in \"\(L10n.riskTitle(risk, lang: vm.language))\"."
                    ),
                    actionTitle: vm.report == nil ? t("Сканировать диск", "Scan disk") : nil,
                    actionDisabled: vm.isScanning || vm.isCleaning,
                    action: vm.report == nil ? { Task { await vm.runScan() } } : nil
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { item in
                            FindingNeoRow(
                                item: item,
                                accent: accentColor,
                                language: vm.language,
                                onToggle: { vm.toggleSelection(id: item.id) },
                                onExplain: { vm.explainFile(item.path, finding: item) },
                                onIgnore: { vm.ignoreFinding(path: item.path) }
                            )
                        }
                    }
                    .padding(18)
                }
            }
        }
    }
}

private struct FindingNeoRow: View {
    let item: Finding
    let accent: Color
    let language: AppLanguage
    let onToggle: () -> Void
    let onExplain: () -> Void
    let onIgnore: () -> Void

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: language)
    }

    var body: some View {
        NeoRowCard(accentBar: item.isBlockedBySafety ? NeoTheme.crimson : accent, isSelected: item.isSelected) {
            HStack(alignment: .top, spacing: 12) {
                NeoCheckbox(
                    label: item.title(language),
                    isChecked: item.isSelected,
                    disabled: item.isBlockedBySafety,
                    action: onToggle
                )
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(item.title(language))
                            .font(NeoTheme.heading(13))
                            .foregroundStyle(NeoTheme.ink)
                        if item.source == .aiEstimate {
                            NeoTag(text: t("AI-ОЦЕНКА", "AI ESTIMATE"), color: NeoTheme.teal)
                        }
                        if item.isBlockedBySafety {
                            NeoTag(text: t("ЗАБЛОКИРОВАНО", "BLOCKED"), color: NeoTheme.crimson, inverted: true)
                        }
                    }

                    Text(item.path)
                        .font(NeoTheme.micro(11))
                        .foregroundStyle(NeoTheme.inkMuted)
                        .lineLimit(1)
                        .textSelection(.enabled)

                    Text(L10n.core(item.explanation, lang: language))
                        .font(NeoTheme.body(11.5, weight: .regular))
                        .foregroundStyle(NeoTheme.ink)

                    Text("\(t("ПОСЛЕДСТВИЯ", "IMPACT")): \(L10n.core(item.consequence, lang: language))")
                        .font(NeoTheme.micro(10.5))
                        .foregroundStyle(NeoTheme.inkMuted)

                    ForEach(item.warnings, id: \.self) { w in
                        HStack(spacing: 5) {
                            NeoIcon(glyph: .warning, size: 11, color: NeoTheme.amber)
                            Text(L10n.core(w, lang: language))
                                .font(NeoTheme.micro(10.5))
                                .foregroundStyle(NeoTheme.amber)
                        }
                    }
                }

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 6) {
                    Text(ByteFormat.string(item.estimatedBytes, approximate: item.isApproximateSize))
                        .font(NeoTheme.heading(14).monospacedDigit())
                        .foregroundStyle(NeoTheme.ink)
                    Text(item.isBlockedBySafety ? t("Защищено", "Protected") : L10n.actionName(item.action, lang: language))
                        .font(NeoTheme.micro(10))
                        .foregroundStyle(NeoTheme.inkMuted)
                        .multilineTextAlignment(.trailing)
                    HStack(spacing: 6) {
                        InsightButton(language: language, action: onExplain)
                        NeoButton(title: "", icon: .eyeSlash, variant: .secondary, compact: true, action: onIgnore)
                            .help(t("Добавить в список исключений", "Add to Ignore List"))
                        NeoButton(title: "", icon: .folder, variant: .secondary, compact: true) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                        }
                        .help(t("Показать в Finder", "Reveal in Finder"))
                    }
                }
            }
        }
    }
}

struct GrayZoneView: View {
    @Bindable var vm: CleanerViewModel

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    var body: some View {
        let nodes = (vm.report?.grayZoneNodes ?? []).filter { node in
            !IgnoreListStore().isIgnored(node.path, ignoredPaths: vm.ignoredPaths)
        }
        let verdicts = Dictionary(vm.findings.filter { $0.source == .aiEstimate }.map { ($0.path, $0) },
                                  uniquingKeysWith: { first, _ in first })
        let submitted = Set(vm.currentPayload?.originalPathById.values.map { $0 } ?? [])
        let totalBytes = nodes.reduce(Int64(0)) { $0 + $1.allocatedBytes }

        VStack(spacing: 0) {
            NeoPageHeader(
                glyph: .folderQuestion,
                title: t("Серая зона", "Gray Zone"),
                subtitle: t(
                    "Нераспознанные папки ≥ 50 МБ. AI-вердикты ограничены Группой B и никогда не отмечаются автоматически.",
                    "Unclassified folders ≥ 50 MB. AI verdicts are capped at Group B and never auto-selected."
                ),
                metric: nodes.isEmpty ? nil : "\(nodes.count) · \(ByteFormat.string(totalBytes))",
                accent: NeoTheme.cobalt
            ) {
                NeoButton(title: t("Данные для ИИ", "Data for AI"), icon: .eye, variant: .secondary, compact: true) {
                    vm.showPayloadInspector = true
                }
                NeoButton(
                    title: vm.isAnalyzingAI ? t("Анализ...", "Analyzing...") : t("AI-триаж", "AI triage"),
                    icon: .chip,
                    variant: .primary,
                    compact: true,
                    disabled: vm.isAnalyzingAI || vm.isScanning || vm.checkingAI || vm.isCleaning || vm.currentPayload?.items.isEmpty != false || !vm.aiConfig.isEnabled
                ) {
                    Task { await vm.runAIOnGrayZone() }
                }
            }

            if !vm.aiConfig.isEnabled {
                HStack(spacing: 10) {
                    NeoIcon(glyph: .warning, size: 14, color: NeoTheme.amber)
                    Text(t(
                        "AI-триаж выключен. Включите его в Настройках (BYOK или локальный Ollama/LM Studio).",
                        "AI triage is disabled. Enable it in Settings (BYOK or local Ollama/LM Studio)."
                    ))
                    .font(NeoTheme.body(11.5, weight: .regular))
                    .foregroundStyle(NeoTheme.ink)
                    Spacer()
                    NeoButton(title: t("Настройки", "Settings"), variant: .secondary, compact: true) {
                        vm.settingsPage = .ai
                        vm.selectedSection = .settings
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(NeoTheme.amber.opacity(0.12))
                .overlay(Rectangle().strokeBorder(NeoTheme.amber, lineWidth: 1.5))
                .padding(.horizontal, 18)
                .padding(.top, 14)
            }

            if !nodes.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(nodes) { node in
                            NeoRowCard(accentBar: NeoTheme.cobalt) {
                                HStack(spacing: 12) {
                                    NeoIcon(glyph: .folder, size: 16, color: NeoTheme.cobalt)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(node.name)
                                            .font(NeoTheme.heading(13))
                                            .foregroundStyle(NeoTheme.ink)
                                        Text(node.path)
                                            .font(NeoTheme.micro(11))
                                            .foregroundStyle(NeoTheme.inkMuted)
                                            .lineLimit(1)
                                            .textSelection(.enabled)
                                        if let verdict = verdicts[node.path] {
                                            Text("[\(verdict.risk.rawValue)] \(L10n.core(verdict.category, lang: vm.language)) · \(L10n.core(verdict.explanation, lang: vm.language))")
                                                .font(NeoTheme.body(12))
                                            Text(L10n.core(verdict.consequence, lang: vm.language))
                                                .font(NeoTheme.micro(11))
                                                .foregroundStyle(NeoTheme.inkMuted)
                                        } else if !submitted.contains(node.path) {
                                            Text(t("Вне пакета AI", "Outside AI batch")).font(NeoTheme.micro(11))
                                        }
                                    }
                                    Spacer()
                                    Text(ByteFormat.string(node.allocatedBytes, approximate: node.hasHardlinksDeduplicated))
                                        .font(NeoTheme.heading(13.5).monospacedDigit())
                                        .foregroundStyle(NeoTheme.ink)
                                    NeoButton(title: "", icon: .folder, variant: .secondary, compact: true) {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)])
                                    }
                                    .help(t("Показать в Finder", "Reveal in Finder"))
                                }
                            }
                        }
                    }
                    .padding(18)
                }
            } else {
                // The quick cache check does not look for unclassified folders.
                let audited = vm.report != nil && !vm.cacheReport
                NeoEmptyState(
                    glyph: .folderQuestion,
                    title: audited ? t("Серая зона пуста", "Gray Zone Is Empty") : t("Серая зона не проверена", "Gray Zone Not Checked"),
                    description: audited ? t("Нераспознанных папок не найдено.", "No unclassified folders were found.") : t(
                        "Запустите аудит диска, чтобы увидеть нераспознанные крупные папки.",
                        "Run a disk audit to list unclassified large folders."
                    ),
                    actionTitle: audited ? nil : t("Сканировать диск", "Scan disk"),
                    actionDisabled: vm.isScanning || vm.isCleaning,
                    action: audited ? nil : { Task { await vm.runScan() } }
                )
            }
        }
    }
}
