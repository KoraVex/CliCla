import SwiftUI
import AppKit
import CliClaCore

struct LargeFilesView: View {
    @Bindable var vm: CleanerViewModel
    @State private var searchText: String = ""
    @State private var selectedCategory: LargeFileCategory? = nil
    @State private var minAgeDays: Int = 0
    @State private var selectedIDs = Set<String>()
    @State private var filePendingTrash: LargeFileRecord?
    @State private var showConfirmBatchTrash: Bool = false

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    private func categoryLabel(_ cat: LargeFileCategory) -> String {
        switch cat {
        case .video: return t("Видео", "Video")
        case .archive: return t("Архивы", "Archives")
        case .diskImage: return t("Образы дисков", "Disk Images")
        case .vmOrModel: return t("VM и AI-модели", "VMs & AI Models")
        case .document: return t("Документы", "Documents")
        case .audio: return t("Аудио", "Audio")
        case .image: return t("Изображения", "Images")
        case .other: return t("Прочее", "Other")
        }
    }

    private var filteredFiles: [LargeFileRecord] {
        vm.largeFiles.filter { rec in
            if let cat = selectedCategory, rec.category != cat { return false }
            if rec.ageDays < minAgeDays { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                return rec.name.localizedCaseInsensitiveContains(q) || rec.path.localizedCaseInsensitiveContains(q)
            }
            return true
        }
    }

    var body: some View {
        let items = filteredFiles
        let totalFilteredBytes = items.reduce(Int64(0)) { $0 + $1.allocatedBytes }

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("Крупные и старые файлы", "Large & Old Files"))
                            .font(.headline)
                        Text(t(
                            "100% локальный поиск (никогда не отправляется в AI). Библиотеки Фото/Музыки и .app пропускаются.",
                            "100% local scan (never sent to AI). Photos/Music libraries and .app bundles are skipped."
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await vm.scanLargeFiles() }
                    } label: {
                        Label(
                            vm.isScanningLargeFiles ? t("Сканирую...", "Scanning...") : t("Сканировать", "Scan"),
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isScanningLargeFiles)
                }

                HStack(spacing: 12) {
                    Picker(t("Размер", "Min Size"), selection: $vm.largeFileMinMB) {
                        Text("≥ 50 MB").tag(50)
                        Text("≥ 100 MB").tag(100)
                        Text("≥ 250 MB").tag(250)
                        Text("≥ 500 MB").tag(500)
                        Text("≥ 1 GB").tag(1024)
                    }
                    .frame(maxWidth: 180)
                    .onChange(of: vm.largeFileMinMB) { _, _ in
                        Task { await vm.scanLargeFiles() }
                    }

                    Picker(t("Возраст", "Age"), selection: $minAgeDays) {
                        Text(t("Любой", "Any")).tag(0)
                        Text(t("> 30 дн.", "> 30d")).tag(30)
                        Text(t("> 90 дн.", "> 90d")).tag(90)
                        Text(t("> 1 года", "> 1y")).tag(365)
                    }
                    .frame(maxWidth: 165)

                    Picker(t("Тип", "Kind"), selection: $selectedCategory) {
                        Text(t("Все типы", "All Kinds")).tag(Optional<LargeFileCategory>.none)
                        ForEach(LargeFileCategory.allCases) { cat in
                            Text(categoryLabel(cat)).tag(Optional(cat))
                        }
                    }
                    .frame(maxWidth: 200)

                    Spacer()

                    Text("\(items.count) • \(ByteFormat.string(totalFilteredBytes))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if !selectedIDs.isEmpty {
                    let selectedRecords = items.filter { selectedIDs.contains($0.id) }
                    let selBytes = selectedRecords.reduce(Int64(0)) { $0 + $1.allocatedBytes }
                    HStack(spacing: 10) {
                        Text(t(
                            "Выбрано: \(selectedRecords.count) (\(ByteFormat.string(selBytes)))",
                            "Selected: \(selectedRecords.count) (\(ByteFormat.string(selBytes)))"
                        ))
                        .font(.caption.bold())
                        Spacer()
                        Button(t("Снять выбор", "Clear")) { selectedIDs.removeAll() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button(role: .destructive) {
                            if vm.isDryRun {
                                Task {
                                    await vm.trashLargeFiles(selectedRecords)
                                    selectedIDs.removeAll()
                                }
                            } else {
                                showConfirmBatchTrash = true
                            }
                        } label: {
                            Label(
                                vm.isDryRun ? "Dry-Run (\(selectedRecords.count))" : t("В Корзину (\(selectedRecords.count))", "Trash Selected (\(selectedRecords.count))"),
                                systemImage: "trash"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(vm.isDryRun ? .blue : .red)
                        .controlSize(.small)
                        .disabled(vm.isCleaning)
                    }
                }
            }
            .padding(16)

            Divider()

            if items.isEmpty && !vm.isScanningLargeFiles {
                ContentUnavailableView(
                    t("Крупных файлов не найдено", "No Large Files Found"),
                    systemImage: "doc.badge.clock",
                    description: Text(t(
                        "Нажмите «Сканировать» или ослабьте фильтры размера и возраста.",
                        "Click \"Scan\" or relax the size and age filters."
                    ))
                )
            } else {
                List(items) { rec in
                    HStack(spacing: 12) {
                        Button {
                            if selectedIDs.contains(rec.id) {
                                selectedIDs.remove(rec.id)
                            } else {
                                selectedIDs.insert(rec.id)
                            }
                        } label: {
                            Image(systemName: selectedIDs.contains(rec.id) ? "checkmark.square.fill" : "square")
                                .foregroundStyle(selectedIDs.contains(rec.id) ? Color.accentColor : .secondary)
                        }
                        .buttonStyle(.plain)

                        Image(systemName: rec.category.systemImage)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(width: 24)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(rec.name)
                                    .font(.headline)
                                    .lineLimit(1)
                                Text(categoryLabel(rec.category))
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(.secondary.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.secondary)
                                if rec.isICloudFile {
                                    Text("iCloud")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(.cyan.opacity(0.18), in: Capsule())
                                        .foregroundStyle(.cyan)
                                }
                                if rec.ageDays >= 90 {
                                    Text(t("\(rec.ageDays) дн.", "\(rec.ageDays)d old"))
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(.orange.opacity(0.16), in: Capsule())
                                        .foregroundStyle(.orange)
                                }
                            }
                            Text(rec.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .textSelection(.enabled)
                        }

                        Spacer()

                        Text(ByteFormat.string(rec.allocatedBytes))
                            .font(.headline.monospacedDigit())

                        if rec.isICloudFile {
                            Button {
                                Task { await vm.evictICloudFile(rec) }
                            } label: {
                                Label(t("Только в iCloud", "Keep in iCloud"), systemImage: "icloud.and.arrow.up")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .disabled(vm.isCleaning)
                        }

                        Button {
                            vm.quickLook(path: rec.path)
                        } label: {
                            Image(systemName: "eye")
                        }
                        .buttonStyle(.borderless)
                        .help(t("Быстрый просмотр (Quick Look)", "Quick Look"))

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rec.path)])
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)
                        .help(t("Показать в Finder", "Reveal in Finder"))

                        Button(role: .destructive) {
                            filePendingTrash = rec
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
        .searchable(text: $searchText, prompt: t("Поиск по имени или пути...", "Search by name or path..."))
        .navigationTitle(t("Крупные файлы", "Large & Old Files"))
        .task {
            if vm.largeFiles.isEmpty {
                await vm.scanLargeFiles()
            }
        }
        .alert(t("Перенести файл в Корзину?", "Move file to Trash?"), isPresented: Binding(
            get: { filePendingTrash != nil },
            set: { if !$0 { filePendingTrash = nil } }
        )) {
            Button(t("Отмена", "Cancel"), role: .cancel) { filePendingTrash = nil }
            if let rec = filePendingTrash {
                Button(
                    vm.isDryRun ? "Dry-Run" : t("В Корзину (\(ByteFormat.string(rec.allocatedBytes)))", "Move to Trash (\(ByteFormat.string(rec.allocatedBytes)))"),
                    role: .destructive
                ) {
                    Task {
                        await vm.trashLargeFile(rec)
                        filePendingTrash = nil
                    }
                }
            }
        } message: {
            if let rec = filePendingTrash {
                Text(t(
                    "Файл \(rec.name) будет \(vm.isDryRun ? "проверен в режиме Dry-Run" : "перенесён в Корзину (можно восстановить)").",
                    "File \(rec.name) will be \(vm.isDryRun ? "checked in Dry-Run mode" : "moved to Trash (recoverable)")."
                ))
            }
        }
        .alert(t("Перенести выбранные файлы в Корзину?", "Move selected files to Trash?"), isPresented: $showConfirmBatchTrash) {
            Button(t("Отмена", "Cancel"), role: .cancel) {}
            Button(t("В Корзину (\(selectedIDs.count))", "Move to Trash (\(selectedIDs.count))"), role: .destructive) {
                let batch = items.filter { selectedIDs.contains($0.id) }
                Task {
                    await vm.trashLargeFiles(batch)
                    selectedIDs.removeAll()
                }
            }
        } message: {
            Text(t("Выбранные файлы будут перенесены в Корзину (можно восстановить).", "Selected files will be moved to Trash (recoverable)."))
        }
    }
}
