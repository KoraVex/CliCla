import SwiftUI
import AppKit
import CliClaCore

struct ProjectArtifactsView: View {
    @Bindable var vm: CleanerViewModel
    @State private var searchText: String = ""
    @State private var minInactiveDays: Int = 0
    @State private var hideActiveProjects: Bool = false
    @State private var artifactPendingTrash: ProjectArtifactRecord?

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
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("Сборочные артефакты проектов", "Project Build Artifacts"))
                            .font(.headline)
                        Text(t(
                            "Находит node_modules, target, .venv, .build, Pods, .next и .turbo. Проекты с открытыми процессами помечаются отдельно.",
                            "Finds node_modules, target, .venv, .build, Pods, .next, and .turbo. Projects with open processes are flagged."
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await vm.scanProjectArtifacts() }
                    } label: {
                        Label(
                            vm.isScanningProjects ? t("Сканирую...", "Scanning...") : t("Сканировать проекты", "Scan Projects"),
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isScanningProjects)
                }

                HStack(spacing: 14) {
                    Picker(t("Неактивен", "Inactive"), selection: $minInactiveDays) {
                        Text(t("Любой срок", "Any age")).tag(0)
                        Text(t("≥ 14 дн.", "≥ 14d")).tag(14)
                        Text(t("≥ 30 дн.", "≥ 30d")).tag(30)
                        Text(t("≥ 90 дн.", "≥ 90d")).tag(90)
                    }
                    .frame(maxWidth: 185)

                    Toggle(t("Скрыть активные проекты", "Hide active projects"), isOn: $hideActiveProjects)

                    Spacer()

                    Text("\(items.count) • \(ByteFormat.string(totalBytes))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)

            Divider()

            if items.isEmpty && !vm.isScanningProjects {
                ContentUnavailableView(
                    t("Артефактов сборок не найдено", "No Build Artifacts Found"),
                    systemImage: "hammer.fill",
                    description: Text(t(
                        "Нажмите «Сканировать проекты» для поиска node_modules, target, .venv, .build и Pods.",
                        "Click \"Scan Projects\" to find node_modules, target, .venv, .build, and Pods."
                    ))
                )
            } else {
                List(items) { rec in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("\(rec.projectName) / \(rec.artifactName)")
                                    .font(.headline)
                                Text(rec.ecosystem)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(.blue.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.blue)
                                if rec.isActive {
                                    Text(t("Активен (\(rec.activeProcesses.prefix(2).joined(separator: ", ")))", "Active (\(rec.activeProcesses.prefix(2).joined(separator: ", ")))"))
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(.orange.opacity(0.18), in: Capsule())
                                        .foregroundStyle(.orange)
                                } else if rec.inactiveDays >= 30 {
                                    Text(t("Неактивен \(rec.inactiveDays) дн.", "Inactive \(rec.inactiveDays)d"))
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(.green.opacity(0.16), in: Capsule())
                                        .foregroundStyle(.green)
                                }
                            }
                            Text(rec.artifactPath)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .textSelection(.enabled)
                        }

                        Spacer()

                        Text(ByteFormat.string(rec.allocatedBytes))
                            .font(.headline.monospacedDigit())

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rec.artifactPath)])
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)
                        .help(t("Показать в Finder", "Reveal in Finder"))

                        Button(role: .destructive) {
                            artifactPendingTrash = rec
                        } label: {
                            Label(vm.isDryRun ? "Dry-Run" : t("В Корзину", "Trash"), systemImage: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .tint(vm.isDryRun ? .blue : .red)
                        .disabled(vm.isCleaning)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
        .searchable(text: $searchText, prompt: t("Поиск по проекту или стеку...", "Search by project or ecosystem..."))
        .navigationTitle(t("Сборки проектов", "Project Builds"))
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
                    vm.isDryRun ? "Dry-Run" : t("В Корзину (\(ByteFormat.string(rec.allocatedBytes)))", "Move to Trash (\(ByteFormat.string(rec.allocatedBytes)))"),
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
                    "\(rec.projectName)/\(rec.artifactName) (\(rec.ecosystem)) будет перенесена в Корзину. Исходный код проекта не затрагивается.",
                    "\(rec.projectName)/\(rec.artifactName) (\(rec.ecosystem)) will be moved to Trash. Project source code is untouched."
                ))
            }
        }
    }
}
