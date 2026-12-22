import SwiftUI
import AppKit
import CliClaCore

struct LargeFilesView: View {
    @Bindable var vm: CleanerViewModel
    @State private var searchText: String = ""
    @State private var selectedCategory: LargeFileCategory? = nil
    @State private var minAgeDays: Int = 0
    @State private var selectedIDs = Set<String>()
    @State private var pendingEviction: LargeFileRecord?
    @State private var filePendingTrash: LargeFileRecord?
    @State private var showConfirmBatchTrash: Bool = false

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    private func categoryLabel(_ cat: LargeFileCategory) -> String {
        switch cat {
        case .video: return t("Видео", "Video")
        case .archive: return t("Архивы", "Archives")
        case .diskImage: return t("Образы", "Disk Images")
        case .vmOrModel: return t("VM / AI", "VMs / AI")
        case .document: return t("Документы", "Docs")
        case .audio: return t("Аудио", "Audio")
        case .image: return t("Фото", "Images")
        case .database: return t("Базы данных", "Databases")
        case .executable: return t("Программы", "Executables")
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
            NeoPageHeader(
                glyph: .fileHeavy,
                title: t("Крупные файлы", "Large Files"),
                subtitle: t(
                    "Глубина 8, до 300 файлов. Библиотеки Фото/Музыки и бандлы .app пропускаются.",
                    "Depth 8, up to 300 files. Photos/Music libraries and .app bundles are skipped."
                ),
                metric: items.isEmpty ? nil : "\(items.count) · \(ByteFormat.string(totalFilteredBytes))",
                accent: NeoTheme.cobalt
            ) {
                Menu {
                    Button(t("Добавить папку…", "Add folder…")) {
                        let dialog = NSOpenPanel()
                        dialog.canChooseDirectories = true
                        dialog.canChooseFiles = false
                        dialog.resolvesAliases = false
                        guard dialog.runModal() == .OK else { return }
                        guard case let .folder(path) = FinderTarget.parse(dialog.urls) else {
                            vm.errorBanner = t("Выберите локальную папку в домашнем каталоге.", "Select a local folder inside your home directory.")
                            return
                        }
                        if !vm.extraRoots.contains(path) { vm.extraRoots.append(path) }
                        selectedIDs.removeAll()
                        Task { await vm.scanLargeFiles() }
                    }
                    ForEach(vm.extraRoots, id: \.self) { path in
                        Button("− " + path) {
                            vm.extraRoots.removeAll { $0 == path }
                            selectedIDs.removeAll()
                            Task { await vm.scanLargeFiles() }
                        }
                    }
                } label: { Label(t("Папки", "Folders") + " +\(vm.extraRoots.count)", systemImage: "folder") }
                .fixedSize().disabled(vm.isScanningLargeFiles)
                NeoButton(
                    title: vm.isScanningLargeFiles ? t("СКАН...", "SCAN...") : t("Сканировать", "Scan"),
                    icon: .refresh,
                    variant: .primary,
                    compact: true,
                    disabled: vm.isScanningLargeFiles
                ) {
                    Task { await vm.scanLargeFiles() }
                }
            }

            // Filter Strip
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    NeoSearchField(text: $searchText, placeholder: t("Поиск по имени или пути...", "Search name or path..."))
                        .frame(maxWidth: 280)

                    Picker(t("Размер", "Size"), selection: $vm.largeFileMinMB) {
                        Text("≥ 50 MB").tag(50)
                        Text("≥ 100 MB").tag(100)
                        Text("≥ 250 MB").tag(250)
                        Text("≥ 500 MB").tag(500)
                        Text("≥ 1 GB").tag(1024)
                    }
                    .frame(maxWidth: 160)
                    .onChange(of: vm.largeFileMinMB) { _, _ in
                        Task { await vm.scanLargeFiles() }
                    }

                    Picker(t("Возраст", "Age"), selection: $minAgeDays) {
                        Text(t("Любой", "Any")).tag(0)
                        Text(t("> 30 дн.", "> 30d")).tag(30)
                        Text(t("> 90 дн.", "> 90d")).tag(90)
                        Text(t("> 1 года", "> 1y")).tag(365)
                    }
                    .frame(maxWidth: 150)

                    Picker(t("Тип", "Kind"), selection: $selectedCategory) {
                        Text(t("Все типы", "All")).tag(Optional<LargeFileCategory>.none)
                        ForEach(LargeFileCategory.allCases) { cat in
                            Text(categoryLabel(cat)).tag(Optional(cat))
                        }
                    }
                    .frame(width: 205)

                    Spacer()
                }

                if !selectedIDs.isEmpty {
                    let selectedRecords = items.filter { selectedIDs.contains($0.id) }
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

            if items.isEmpty && vm.isScanningLargeFiles {
                ProgressView(t("Поиск…", "Searching…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                NeoEmptyState(
                    glyph: .fileHeavy,
                    title: t("Крупных файлов не найдено", "No Large Files Found"),
                    description: t(
                        "Запустите поиск или уменьшите минимальный размер в фильтре.",
                        "Run a scan or lower the minimum file size filter."
                    )
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { rec in
                            let isSel = selectedIDs.contains(rec.id)
                            NeoRowCard(accentBar: rec.ageDays >= 90 ? NeoTheme.amber : NeoTheme.slate, isSelected: isSel) {
                                HStack(spacing: 12) {
                                    NeoCheckbox(label: rec.name, isChecked: isSel) {
                                        if isSel { selectedIDs.remove(rec.id) } else { selectedIDs.insert(rec.id) }
                                    }

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(rec.name)
                                                .font(NeoTheme.heading(13))
                                                .foregroundStyle(NeoTheme.ink)
                                                .lineLimit(1)
                                            NeoTag(text: categoryLabel(rec.category), color: NeoTheme.slate)
                                            if rec.isICloudFile {
                                                NeoTag(text: "iCloud", color: NeoTheme.teal)
                                            }
                                            if rec.ageDays >= 90 {
                                                NeoTag(text: t("\(rec.ageDays) ДН.", "\(rec.ageDays)D"), color: NeoTheme.amber)
                                            }
                                        }
                                        Text(rec.path)
                                            .font(NeoTheme.micro(11))
                                            .foregroundStyle(NeoTheme.inkMuted)
                                            .lineLimit(1)
                                            .textSelection(.enabled)
                                    }

                                    Spacer()

                                    Text(ByteFormat.string(rec.allocatedBytes))
                                        .font(NeoTheme.heading(13.5).monospacedDigit())
                                        .foregroundStyle(NeoTheme.ink)

                                    if rec.isICloudFile {
                                        NeoButton(
                                            title: t("Убрать загрузку", "Remove download"),
                                            icon: .cloudUp,
                                            variant: .secondary,
                                            compact: true,
                                            disabled: vm.isCleaning
                                        ) {
                                            pendingEviction = rec
                                        }
                                    }

                                    InsightButton(language: vm.language) { vm.explainFile(rec.path) }
                                    NeoButton(title: "", icon: .eye, variant: .secondary, compact: true) {
                                        vm.quickLook(path: rec.path)
                                    }
                                    .help(t("Быстрый просмотр", "Quick Look"))

                                    NeoButton(title: "", icon: .folder, variant: .secondary, compact: true) {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rec.path)])
                                    }
                                    .help(t("Показать в Finder", "Reveal in Finder"))

                                    NeoButton(
                                        title: t("УДАЛИТЬ", "TRASH"),
                                        icon: .trash,
                                        variant: .danger,
                                        compact: true,
                                        disabled: vm.isCleaning
                                    ) {
                                        filePendingTrash = rec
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
            if vm.largeFiles.isEmpty {
                await vm.scanLargeFiles()
            }
        }
        .alert(t("Убрать загрузку с Mac?", "Remove download from Mac?"), isPresented: Binding(
            get: { pendingEviction != nil }, set: { if !$0 { pendingEviction = nil } }
        ), presenting: pendingEviction) { record in
            Button(t("Отмена", "Cancel"), role: .cancel) {}
            Button(t("Убрать загрузку", "Remove download"), role: .destructive) {
                Task { await vm.evictICloudFile(record) }
            }
        } message: { record in
            Text(record.path + "\n" + t("Файл останется в iCloud. Для повторной загрузки потребуется интернет.", "The file stays in iCloud. Downloading it again requires internet access."))
        }
        .alert(t("Перенести файл в Корзину?", "Move file to Trash?"), isPresented: Binding(
            get: { filePendingTrash != nil },
            set: { if !$0 { filePendingTrash = nil } }
        )) {
            Button(t("Отмена", "Cancel"), role: .cancel) { filePendingTrash = nil }
            if let rec = filePendingTrash {
                Button(
                    t("В Корзину (\(ByteFormat.string(rec.allocatedBytes)))", "Move to Trash (\(ByteFormat.string(rec.allocatedBytes)))"),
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
                    "Файл \(rec.name) будет перенесён в Корзину (можно восстановить).",
                    "File \(rec.name) will be moved to Trash (recoverable)."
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
