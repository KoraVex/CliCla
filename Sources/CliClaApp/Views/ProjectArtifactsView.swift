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
                title: t("Сборки проектов", "Project Builds"),
                subtitle: t(
                    "Находит node_modules, target, .venv, .build, Pods, .next и .turbo. Глубина 12, от 20 МиБ.",
                    "Finds node_modules, target, .venv, .build, Pods, .next, and .turbo. Depth 12, ≥ 20 MiB."
                ),
                metric: items.isEmpty ? nil : "\(items.count) · \(ByteFormat.string(totalBytes))",
                accent: NeoTheme.cobalt
            ) {
                NeoButton(
                    title: vm.isScanningProjects ? t("СКАН...", "SCAN...") : t("Сканировать", "Scan"),
                    icon: .refresh,
                    variant: .primary,
                    compact: true,
                    disabled: vm.isScanningProjects
                ) {
                    Task { await vm.scanProjectArtifacts() }
                }
            }

            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    NeoSearchField(text: $searchText, placeholder: t("Проект, путь или стек...", "Project, path, or stack..."))
                        .frame(maxWidth: 280)

                    Picker(t("Неактивен", "Inactive"), selection: $minInactiveDays) {
                        Text(t("Любой срок", "Any age")).tag(0)
                        Text(t("≥ 14 дн.", "≥ 14d")).tag(14)
                        Text(t("≥ 30 дн.", "≥ 30d")).tag(30)
                        Text(t("≥ 90 дн.", "≥ 90d")).tag(90)
                    }
                    .frame(width: 205)

                    HStack(spacing: 7) {
                        NeoToggle(label: t("Скрыть активные", "Hide active"), isOn: $hideActiveProjects, onColor: NeoTheme.cobalt, offColor: NeoTheme.slate)
                        Text(t("Скрыть активные", "Hide active"))
                            .font(NeoTheme.label(11))
                            .foregroundStyle(NeoTheme.ink)
                    }

                    Spacer()
                }

                if !selectedIDs.isEmpty {
                    let selectedRecords = items.filter { !$0.isProtected && selectedIDs.contains($0.id) }
                    let selBytes = selectedRecords.reduce(Int64(0)) { $0 + $1.allocatedBytes }
                    HStack(spacing: 10) {
                        NeoTag(
                            text: t("ВЫБРАНО: \(selectedRecords.count) · \(ByteFormat.string(selBytes))", "SELECTED: \(selectedRecords.count) · \(ByteFormat.string(selBytes))"),
                            color: NeoTheme.cobalt,
                            inverted: true
                        )
                        Spacer()
                        NeoButton(title: t("СНЯТЬ", "CLEAR"), variant: .secondary, compact: true) {
                            selectedIDs.removeAll()
                        }
                        NeoButton(
                            title: t("В КОРЗИНУ (\(selectedRecords.count))", "TRASH (\(selectedRecords.count))"),
                            icon: .trash,
                            variant: .danger,
                            compact: true,
                            disabled: vm.isCleaning
                        ) {
                            showConfirmBatchTrash = true
                        }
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
                ProgressView(t("Поиск…", "Searching…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                NeoEmptyState(
                    glyph: .hammer,
                    title: t("Артефактов сборок не найдено", "No Build Artifacts Found"),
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
                                                NeoTag(text: t("НЕТ LOCK-ФАЙЛА", "NO LOCKFILE"), color: NeoTheme.amber)
                                            }
                                            if rec.isActive {
                                                NeoTag(
                                                    text: t("АКТИВЕН (\(rec.activeProcesses.prefix(2).joined(separator: ", ")))", "ACTIVE (\(rec.activeProcesses.prefix(2).joined(separator: ", ")))"),
                                                    color: NeoTheme.amber
                                                )
                                            } else if rec.isProtected {
                                                NeoTag(text: t("ЗАЩИЩЕНО", "PROTECTED"), color: NeoTheme.amber)
                                            } else if rec.inactiveDays >= 30 {
                                                NeoTag(
                                                    text: t("ОЦЕНКА ПРОСТОЯ \(rec.inactiveDays) ДН.", "EST. IDLE \(rec.inactiveDays)D"),
                                                    color: NeoTheme.phosphor
                                                )
                                            }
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
                                        title: t("УДАЛИТЬ", "TRASH"),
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
        }
        .task {
            if vm.projectArtifacts.isEmpty {
                await vm.scanProjectArtifacts()
            }
        }
        .alert(t("Удалить папку сборки в Корзину?", "Move build folder to Trash?"), isPresented: Binding(
            get: { artifactPendingTrash != nil },
            set: { if !$0 { artifactPendingTrash = nil } }
        )) {
            Button(t("Отмена", "Cancel"), role: .cancel) { artifactPendingTrash = nil }
            if let rec = artifactPendingTrash {
                Button(
                    t("В Корзину (\(ByteFormat.string(rec.allocatedBytes)))", "Move to Trash (\(ByteFormat.string(rec.allocatedBytes)))"),
                    role: .destructive
                ) {
                    Task {
                        await vm.trashProjectArtifact(rec)
                        artifactPendingTrash = nil
                    }
                }
            }
        } message: {
            if let rec = artifactPendingTrash {
                Text(t(
                    "\(rec.projectName)/\(rec.artifactName) (\(rec.ecosystem)) будет перенесена в Корзину. Проверьте локальные изменения и возможность восстановления.",
                    "\(rec.projectName)/\(rec.artifactName) (\(rec.ecosystem)) will be moved to Trash. Check local edits and whether dependencies can be restored."
                ))
            }
        }
        .alert(t("Перенести выбранные папки сборок в Корзину?", "Move selected build folders to Trash?"), isPresented: $showConfirmBatchTrash) {
            Button(t("Отмена", "Cancel"), role: .cancel) {}
            Button(t("В Корзину (\(selectedIDs.count))", "Move to Trash (\(selectedIDs.count))"), role: .destructive) {
                let batch = items.filter { !$0.isProtected && selectedIDs.contains($0.id) }
                Task {
                    await vm.trashProjectArtifacts(batch)
                    selectedIDs.removeAll()
                }
            }
        } message: {
            Text(t("Проверьте локальные изменения и возможность восстановления зависимостей.", "Check local edits and whether dependencies can be restored."))
        }
    }
}
