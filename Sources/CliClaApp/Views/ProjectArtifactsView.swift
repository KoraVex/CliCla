import SwiftUI
import AppKit
import CliClaCore

struct ProjectArtifactsView: View {
    @Bindable var vm: CleanerViewModel
    @State private var searchText: String = ""
    @State private var minInactiveDays: Int = 0
    @State private var hideActiveProjects: Bool = false
    @State private var selectedIDs = Set<String>()
    @State private var artifactPendingTrash: ProjectArtifactRecord?
    @State private var showConfirmBatchTrash: Bool = false

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    private var filteredArtifacts: [ProjectArtifactRecord] {
        vm.projectArtifacts.filter { rec in
            if hideActiveProjects && rec.isActive { return false }
            if rec.inactiveDays < minInactiveDays { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                return rec.projectName.localizedCaseInsensitiveContains(q)
                    || rec.artifactPath.localizedCaseInsensitiveContains(q)
                    || rec.ecosystem.localizedCaseInsensitiveContains(q)
            }
            return true
        }
    }

    var body: some View {
        let items = filteredArtifacts
        let totalBytes = items.reduce(Int64(0)) { $0 + $1.allocatedBytes }

        VStack(spacing: 0) {
            NeoPageHeader(
                glyph: .hammer,
                title: t("Файлы проектов", "Project Files"),
                subtitle: t(
                    "Папки, которые программы разработки создают заново: node_modules, .build, .venv и другие. Исходный код не затрагивается.",
                    "Folders that developer tools can recreate: node_modules, .build, .venv and others. Your source code is not touched."
                ),
                metric: items.isEmpty ? nil : "\(items.count) · \(ByteFormat.string(totalBytes))",
                accent: NeoTheme.cobalt
            ) {
                ScanButton(vm: vm, scan: .projects, title: t("Сканировать", "Scan"), running: vm.isScanningProjects, icon: .refresh, variant: .primary) {
                    Task { await vm.scanProjectArtifacts() }
                }
            }

            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    NeoSearchField(text: $searchText, placeholder: t("Поиск по проекту или пути...", "Search project or path..."))
                        .frame(maxWidth: 280)

                    NeoSelect(label: t("Не менялся", "Unchanged for"), options: [
                        (0, t("Любой срок", "Any age")), (14, t("≥ 14 дн.", "≥ 14d")),
                        (30, t("≥ 30 дн.", "≥ 30d")), (90, t("≥ 90 дн.", "≥ 90d"))
                    ], selection: $minInactiveDays)

                    HStack(spacing: 7) {
                        NeoToggle(label: t("Скрыть используемые", "Hide in use"), isOn: $hideActiveProjects, onColor: NeoTheme.cobalt, offColor: NeoTheme.slate)
                        Text(t("Скрыть используемые", "Hide in use"))
                            .font(NeoTheme.label(11))
                            .foregroundStyle(NeoTheme.ink)
                    }

                    Spacer()

                    let selectable = Set(items.filter(\.allowsBulkSelection).map(\.id))
                    if !selectable.isEmpty {
                        NeoButton(title: t("Выбрать устаревшие (\(selectable.count))", "Select outdated (\(selectable.count))"), icon: .check, compact: true,
                                  disabled: vm.isCleaning || selectable.isSubset(of: selectedIDs)) { selectedIDs.formUnion(selectable) }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(NeoTheme.surfaceInset)
            .overlay(
                VStack {
                    Spacer()
                    Rectangle().fill(NeoTheme.border).frame(height: 1.5)
                }
            )

            if items.isEmpty && vm.isScanningProjects {
                NeoLoading(title: t("Поиск…", "Searching…"))
            } else if items.isEmpty {
                NeoEmptyState(
                    glyph: .hammer,
                    title: t("Таких папок не найдено", "No Such Folders Found"),
                    description: t(
                        "Ищет node_modules, target, .venv, .build и Pods без удаления исходного кода.",
                        "Scans for node_modules, target, .venv, .build, and Pods without touching source code."
                    )
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { rec in
                            let isSel = selectedIDs.contains(rec.id)
                            let barColor = rec.isActive ? NeoTheme.amber : (rec.inactiveDays >= 30 ? NeoTheme.phosphor : NeoTheme.cobalt)
                            NeoRowCard(accentBar: barColor, isSelected: isSel) {
                                HStack(spacing: 12) {
                                    NeoCheckbox(label: rec.artifactPath, isChecked: isSel) {
                                        if isSel { selectedIDs.remove(rec.id) } else { selectedIDs.insert(rec.id) }
                                    }
                                    .disabled(rec.isProtected)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text("\(rec.projectName) / \(rec.artifactName)")
                                                .font(NeoTheme.heading(13))
                                                .foregroundStyle(NeoTheme.ink)
                                            NeoTag(text: rec.ecosystem, color: NeoTheme.cobalt)
                                            if !rec.hasLockfile {
                                                NeoTag(text: t("ВЕРСИИ НЕ ЗАФИКСИРОВАНЫ", "VERSIONS NOT PINNED"), color: NeoTheme.amber)
                                                    .help(t("Нет файла с точными версиями библиотек. После удаления могут установиться более новые.", "There is no file with exact library versions. Newer ones may be installed after removal."))
                                            }
                                            if rec.isActive {
                                                NeoTag(
                                                    text: t("ИСПОЛЬЗУЕТСЯ (\(rec.activeProcesses.prefix(2).joined(separator: ", ")))", "ACTIVE (\(rec.activeProcesses.prefix(2).joined(separator: ", ")))"),
                                                    color: NeoTheme.amber
                                                )
                                            } else if rec.isProtected {
                                                NeoTag(text: t("ЗАЩИЩЕНО", "PROTECTED"), color: NeoTheme.amber)
                                                    .help(t("В проекте есть несохранённые в Git изменения, сборка недавняя, а коммиты не отправлены, или часть папки не читается. CliCla такое не удаляет.", "The project has changes not saved in Git, the build is recent and its commits are not pushed, or part of the folder cannot be read. CliCla does not remove it."))
                                            } else if let freshness = rec.freshness {
                                                FreshnessTag(freshness: freshness, language: vm.language)
                                            }
                                        }
                                        if let freshness = rec.freshness {
                                            Text(L10n.core(freshness.reason, lang: vm.language))
                                                .font(NeoTheme.micro(10.5))
                                                .foregroundStyle(NeoTheme.inkMuted)
                                        }
                                        Text(rec.artifactPath)
                                            .font(NeoTheme.micro(11))
                                            .foregroundStyle(NeoTheme.inkMuted)
                                            .lineLimit(1)
                                            .textSelection(.enabled)
                                    }

                                    Spacer()

                                    Text(ByteFormat.string(rec.allocatedBytes))
                                        .font(NeoTheme.heading(13.5).monospacedDigit())
                                        .foregroundStyle(NeoTheme.ink)

                                    NeoButton(title: "", icon: .folder, variant: .secondary, compact: true) {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rec.artifactPath)])
                                    }
                                    .help(t("Показать в Finder", "Reveal in Finder"))

                                    NeoButton(
                                        title: t("В Корзину", "Trash"),
                                        icon: .trash,
                                        variant: .danger,
                                        compact: true,
                                        disabled: vm.isCleaning || rec.isProtected
                                    ) {
                                        artifactPendingTrash = rec
                                    }
                                }
                            }
                        }
                    }
                    .padding(18)
                }
            }
            let selected = items.filter { !$0.isProtected && selectedIDs.contains($0.id) }
            if !selected.isEmpty {
                NeoActionBar(title: t("Выбрано: \(selected.count)", "Selected: \(selected.count)"),
                             detail: ByteFormat.string(selected.reduce(Int64(0)) { $0 + $1.allocatedBytes })) {
                    NeoButton(title: t("Снять выбор", "Clear"), compact: true) { selectedIDs.removeAll() }
                    NeoButton(title: t("В Корзину", "Move to Trash"), icon: .trash, variant: .danger, compact: true,
                              disabled: vm.isCleaning) { showConfirmBatchTrash = true }
                }
            }
        }
        .task {
            if vm.projectArtifacts.isEmpty {
                await vm.scanProjectArtifacts()
            }
        }
        .neoConfirm(t("Перенести папку сборки в Корзину?", "Move build folder to Trash?"), isPresented: Binding(
            get: { artifactPendingTrash != nil }, set: { if !$0 { artifactPendingTrash = nil } }),
            confirm: t("В Корзину", "Move to Trash") + " (\(ByteFormat.string(artifactPendingTrash?.allocatedBytes ?? 0)))",
            language: vm.language,
            message: artifactPendingTrash.map { "\($0.projectName)/\($0.artifactName) (\($0.ecosystem))\n" + restoreNote } ?? "") {
            if let rec = artifactPendingTrash { Task { await vm.trashProjectArtifact(rec) } }
        }
        .neoConfirm(t("Перенести папки сборок в Корзину?", "Move build folders to Trash?"), isPresented: $showConfirmBatchTrash,
            confirm: t("В Корзину", "Move to Trash") + " (\(selectedIDs.count))", language: vm.language, message: restoreNote) {
            let batch = items.filter { !$0.isProtected && selectedIDs.contains($0.id) }
            Task {
                await vm.trashProjectArtifacts(batch)
                selectedIDs.removeAll()
            }
        }
    }

    private var restoreNote: String {
        t("Проверьте локальные изменения и возможность восстановить зависимости.", "Check local edits and whether dependencies can be restored.")
    }
}
