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
            return t("Кэши, журналы и временные файлы. Программы создадут их заново.", "Caches, logs and temporary files. Apps will create them again.")
        case .review:
            return t("Обычно это можно удалить, но прочитайте, что изменится.", "Usually fine to remove, but read what will change first.")
        case .personal:
            return t("Личные папки и репозитории с несохранёнными изменениями. Защищены от удаления.", "Personal folders and repositories with unsaved changes. Protected from removal.")
        }
    }

    var body: some View {
        let allItems = vm.findings(for: risk)
        let matching = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? allItems
            : allItems.filter { $0.matches(searchText) }
        // The filter appears only when it changes something: some items here are deleted for good.
        let canFilter = risk != .personal && allItems.contains { $0.action != .moveToTrash }
        let items = trashOnly && canFilter ? matching.filter { $0.action == .moveToTrash && !$0.isBlockedBySafety } : matching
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
                let selectable = Set(items.filter(vm.canBulkSelect).map(\.id))
                if !selectable.isEmpty {
                    NeoButton(title: risk == .review ? t("Выбрать устаревшие (\(selectable.count))", "Select outdated (\(selectable.count))")
                                : selectable.count < allItems.count
                                ? t("Выбрать (\(selectable.count))", "Select (\(selectable.count))") : t("Выбрать все", "Select all"),
                              icon: .check, compact: true, disabled: vm.isCleaning || items.allSatisfy { $0.isSelected || !selectable.contains($0.id) }) {
                        vm.selectAll(selectable)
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
                    if canFilter {
                        NeoModes(labels: [t("Все", "All"), t("Можно вернуть из Корзины", "Restorable from Trash")], second: $trashOnly)
                    }
                    NeoSearchField(
                        text: $searchText,
                        placeholder: t("Поиск по названию или пути...", "Search name or path...")
                    )
                    .frame(maxWidth: 420)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 4)
            }

            if hidden > 0 {
                Text(t("Ещё выбрано в других разделах: \(hidden). Очистка затронет и их.", "Also selected in other sections: \(hidden). Cleanup includes them too."))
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

    /// Closing the app does not make a personal folder removable, so that advice is left out there.
    private var shownWarnings: [String] {
        guard item.risk == .personal, item.isBlockedBySafety else { return item.warnings }
        return item.warnings.filter { !$0.hasPrefix("Используется запущенным процессом") }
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
                            NeoTag(text: t("ПОДСКАЗКА ИИ", "AI HINT"), color: NeoTheme.teal)
                        }
                        if item.isBlockedBySafety {
                            NeoTag(text: t("ЗАЩИЩЕНО", "PROTECTED"), color: NeoTheme.crimson, inverted: true)
                        } else if let freshness = item.freshness {
                            FreshnessTag(freshness: freshness, language: language)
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

                    Text((item.isBlockedBySafety ? "" : t("Что изменится: ", "What changes: "))
                         + L10n.core(item.consequence, lang: language))
                        .font(NeoTheme.micro(10.5))
                        .foregroundStyle(NeoTheme.inkMuted)

                    if !item.isBlockedBySafety, let freshness = item.freshness {
                        Text(L10n.core(freshness.reason, lang: language))
                            .font(NeoTheme.micro(10.5))
                            .foregroundStyle(NeoTheme.inkMuted)
                    }

                    ForEach(shownWarnings, id: \.self) { w in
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
                    // A protected item already has its tag next to the name.
                    Text(item.isBlockedBySafety ? "" : L10n.actionName(item.action, lang: language))
                        .font(NeoTheme.micro(10))
                        .foregroundStyle(NeoTheme.inkMuted)
                        .multilineTextAlignment(.trailing)
                    HStack(spacing: 6) {
                        InsightButton(language: language, action: onExplain)
                        NeoButton(title: "", icon: .eyeSlash, variant: .secondary, compact: true, action: onIgnore)
                            .help(t("Больше не показывать", "Do not show again"))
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

struct FreshnessTag: View {
    let freshness: Freshness
    let language: AppLanguage

    var body: some View {
        switch freshness.state {
        case .current: NeoTag(text: L10n.t("АКТУАЛЬНОЕ", "CURRENT", lang: language), color: NeoTheme.cobalt)
        case .outdated: NeoTag(text: L10n.t("УСТАРЕЛО", "OUTDATED", lang: language), color: NeoTheme.phosphor)
        case .unsure: NeoTag(text: L10n.t("НЕ УВЕРЕН", "NOT SURE", lang: language), color: NeoTheme.amber)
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
                title: t("Нераспознанные папки", "Unrecognized Folders"),
                subtitle: t(
                    "Папки от 50 МБ, назначение которых CliCla не знает. ИИ может подсказать, но решаете вы.",
                    "Folders over 50 MB that CliCla does not know. AI can give a hint, but you decide."
                ),
                metric: nodes.isEmpty ? nil : "\(nodes.count) · \(ByteFormat.string(totalBytes))",
                accent: NeoTheme.cobalt
            ) {
                NeoButton(title: t("Что увидит ИИ", "What AI sees"), icon: .eye, variant: .secondary, compact: true) {
                    vm.showPayloadInspector = true
                }
                NeoButton(
                    title: vm.isAnalyzingAI ? t("Анализ...", "Analyzing...") : t("Анализ ИИ", "AI analysis"),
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
                        "Анализ ИИ выключен. Включите его в настройках: нужен свой ключ или модель на этом Mac.",
                        "AI analysis is off. Turn it on in Settings with your own key or a model on this Mac."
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
                                            Text(t("Не отправляется в ИИ", "Not sent to AI")).font(NeoTheme.micro(11))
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
                    title: audited ? t("Всё распознано", "Everything Is Recognized") : t("Сначала проверьте диск", "Scan Your Disk First"),
                    description: audited ? t("Нераспознанных папок не найдено.", "No unclassified folders were found.") : t(
                        "Запустите проверку диска, чтобы увидеть нераспознанные крупные папки.",
                        "Run a disk scan to list unclassified large folders."
                    ),
                    actionTitle: audited ? nil : t("Сканировать диск", "Scan disk"),
                    actionDisabled: vm.isScanning || vm.isCleaning,
                    action: audited ? nil : { Task { await vm.runScan() } }
                )
            }
        }
    }
}
