import SwiftUI
import AppKit
import CliClaCore

struct DuplicatesView: View {
    @Bindable var vm: CleanerViewModel
    @State private var selectedPaths = Set<String>()
    @State private var showConfirmBatchTrash: Bool = false

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    private var selectedItems: [DuplicateFileItem] {
        vm.duplicateGroups
            .flatMap(\.files)
            .filter { !$0.isReadOnly && selectedPaths.contains($0.path) }
    }

    @State private var similar = false
    @State private var showLocked = false
    var body: some View {
        VStack(spacing: 0) {
            NeoModes(labels: [t("Точные копии", "Exact duplicates"), t("Похожие файлы", "Similar files")], second: $similar)
                .disabled(vm.isScanningDuplicates || vm.isCleaning)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.top, 12)
            if similar { SimilarFilesView(vm: vm) } else { exact }
        }
    }

    @ViewBuilder private var exact: some View {
        let removable = vm.duplicateGroups.filter { !$0.extraCopies.isEmpty }
        let locked = vm.duplicateGroups.filter(\.extraCopies.isEmpty)
        let extras = removable.flatMap(\.extraCopies)
        let extraBytes = removable.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        let selectedBytes = vm.duplicateGroups.reduce(Int64(0)) { $0 + $1.freedBytes(removing: selectedPaths) }

        VStack(spacing: 0) {
            NeoPageHeader(
                glyph: .duplicates,
                title: t("Точные копии", "Exact Duplicates"),
                subtitle: t(
                    "Полностью одинаковые файлы от 1 МБ. Сравнение идёт на этом Mac.",
                    "Completely identical files over 1 MB. Compared on this Mac."
                ),
                metric: extras.isEmpty ? nil : "\(extras.count) · \(ByteFormat.string(extraBytes))",
                accent: NeoTheme.cobalt
            ) {
                ScanButton(vm: vm, scan: .duplicates, title: t("Найти дубликаты", "Find duplicates"), running: vm.isScanningDuplicates, icon: .duplicates, variant: .primary, disabled: vm.isCleaning) {
                    Task {
                        await vm.scanDuplicates()
                        selectedPaths.removeAll()
                    }
                }
            }

            HStack {
                NeoToggle(label: t("Вся домашняя папка", "Entire home folder"), isOn: $vm.extendedDuplicates)
                    .disabled(vm.isScanningDuplicates || vm.isCleaning)
                    .onChange(of: vm.extendedDuplicates) { _, _ in
                        vm.duplicateGroups = []
                        vm.completedDuplicateScan = false
                        selectedPaths.removeAll()
                    }
                Text(t("Вся домашняя папка", "Entire home folder")).font(NeoTheme.body(13)).accessibilityHidden(true)
                Spacer()
                Text(vm.extendedDuplicates
                     ? t("Удалить можно только личные файлы, файлы программ закрыты", "Only personal files can be removed, app files are locked")
                     : t("Загрузки, Рабочий стол, Документы, Фильмы, Музыка, Изображения", "Downloads, Desktop, Documents, Movies, Music, Pictures"))
                    .font(NeoTheme.micro(11))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)

            if !vm.duplicateGroups.isEmpty {
                HStack(spacing: 10) {
                    Text(extras.isEmpty
                         ? t("Лишних личных копий нет", "No extra personal copies")
                         : t("Лишних копий: \(extras.count) · \(ByteFormat.string(extraBytes))", "Extra copies: \(extras.count) · \(ByteFormat.string(extraBytes))"))
                        .font(NeoTheme.heading(13).monospacedDigit())
                    Spacer()
                    if !extras.isEmpty {
                        NeoButton(title: t("Выбрать все копии", "Select all copies"), icon: .check, compact: true,
                                  disabled: vm.isCleaning || selectedPaths == Set(extras.map(\.path))) {
                            selectedPaths = Set(extras.map(\.path))
                        }
                        .help(t("В каждой группе останется один файл с отметкой «Оставить»", "One file marked “Keep” stays in every group"))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(NeoTheme.surfaceInset)
                .overlay(alignment: .bottom) { Rectangle().fill(NeoTheme.border).frame(height: 1.5) }
            }

            if vm.duplicateGroups.isEmpty && vm.isScanningDuplicates {
                NeoLoading(title: t("Поиск…", "Searching…"))
            } else if vm.duplicateGroups.isEmpty {
                NeoEmptyState(
                    glyph: .duplicates,
                    title: vm.completedDuplicateScan
                        ? t("Одинаковых файлов нет", "No identical files")
                        : t("Поиск одинаковых файлов", "Find identical files"),
                    description: t(
                        "CliCla найдёт одинаковые файлы и предложит, какой оставить. Файлы, которые есть только в iCloud, не скачиваются.",
                        "CliCla finds identical files and suggests which one to keep. Files stored only in iCloud are not downloaded."
                    )
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(removable) { panel($0) }
                        if !locked.isEmpty {
                            NeoPanel(title: t("ФАЙЛЫ ПРОГРАММ", "APP FILES"), badge: "\(locked.count)", padding: 12) {
                                HStack(spacing: 12) {
                                    Text(t("Эти копии лежат в программах, проектах или вне личных папок. Без одной из них программа может перестать работать, поэтому их можно только посмотреть.",
                                           "These copies sit in apps, projects or outside your personal folders. An app may stop working without one of them, so they can only be viewed."))
                                        .font(NeoTheme.body(12.5)).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                    NeoButton(title: showLocked ? t("Скрыть", "Hide") : t("Показать", "Show"), icon: .eye, compact: true) { showLocked.toggle() }
                                }
                            }
                            if showLocked { ForEach(locked) { panel($0) } }
                        }
                    }
                    .padding(18)
                }
            }
            if vm.cleaning != nil {
                CleaningBar(vm: vm)
            } else if !selectedItems.isEmpty {
                NeoActionBar(title: t("Выбрано: \(selectedItems.count)", "Selected: \(selectedItems.count)"),
                             detail: ByteFormat.string(selectedBytes)) {
                    NeoButton(title: t("Снять выбор", "Clear"), compact: true) { selectedPaths.removeAll() }
                    NeoButton(title: t("В Корзину", "Move to Trash"), icon: .trash, variant: .danger, compact: true,
                              disabled: vm.isCleaning) { showConfirmBatchTrash = true }
                }
            }
        }
        .neoConfirm(t("Перенести копии в Корзину?", "Move copies to Trash?"), isPresented: $showConfirmBatchTrash,
            confirm: t("В Корзину", "Move to Trash") + " (\(selectedItems.count))", language: vm.language,
            message: t("Освободится \(ByteFormat.string(selectedBytes)) после очистки Корзины. В каждой группе останется одна проверенная копия. Файлы можно вернуть из Корзины.",
                       "This frees \(ByteFormat.string(selectedBytes)) once the Trash is emptied. One verified copy stays in every group. You can restore files from Trash.")) {
            Task {
                await vm.trashDuplicates(selectedItems)
                // What was refused or not reached stays selected.
                selectedPaths.formIntersection(vm.duplicateGroups.flatMap(\.files).map(\.path))
            }
        }
    }

    private func panel(_ group: DuplicateGroup) -> some View {
        NeoPanel(
            title: "\(group.files.first?.name ?? t("ФАЙЛ", "FILE")) · \(t("ФАЙЛОВ", "FILES")): \(group.files.count)",
            badge: "\(ByteFormat.string(group.fileSizeBytes)) · \(t("ЛИШНЕЕ", "EXTRA")) \(ByteFormat.string(group.reclaimableBytes))",
            padding: 10
        ) {
            VStack(spacing: 6) {
                ForEach(group.files) { file in
                    let isSel = selectedPaths.contains(file.path)
                    NeoRowCard(
                        accentBar: file.isSuggestedKeep ? NeoTheme.phosphor : NeoTheme.slate,
                        isSelected: isSel
                    ) {
                        HStack(spacing: 10) {
                            NeoCheckbox(label: file.path, isChecked: isSel) {
                                guard !file.isReadOnly else { return }
                                if isSel {
                                    selectedPaths.remove(file.path)
                                } else if group.files.contains(where: { $0.path != file.path && !$0.isReadOnly && !selectedPaths.contains($0.path) }) {
                                    selectedPaths.insert(file.path)
                                }
                            }
                            .disabled(file.isReadOnly)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(file.name)
                                        .font(NeoTheme.heading(12.5))
                                        .foregroundStyle(NeoTheme.ink)
                                    if file.isReadOnly {
                                        NeoTag(text: file.isServiceCopy
                                               ? t("ФАЙЛ ПРОГРАММЫ", "APP FILE")
                                               : t("ВАШ ФАЙЛ", "YOUR FILE"), color: NeoTheme.slate)
                                    }
                                    if file.cloneSet != nil || file.diskBytes < file.sizeBytes / 2 {
                                        NeoTag(text: t("ОБЩЕЕ МЕСТО", "SHARED SPACE"), color: NeoTheme.slate)
                                            .help(t("macOS хранит такие копии один раз. Пока жива другая копия, место не освободится.",
                                                    "macOS stores such copies once. No space is freed while another copy exists."))
                                    }
                                    if file.isSuggestedKeep {
                                        NeoTag(text: t("ОСТАВИТЬ", "KEEP"), color: NeoTheme.phosphor, inverted: true)
                                    }
                                }
                                Text(file.path)
                                    .font(NeoTheme.micro(11))
                                    .foregroundStyle(NeoTheme.inkMuted)
                                    .lineLimit(1)
                                    .textSelection(.enabled)
                            }

                            Spacer()

                            NeoButton(title: "", icon: .eye, variant: .secondary, compact: true) {
                                vm.quickLook(path: file.path)
                            }
                            .help(t("Быстрый просмотр", "Quick Look"))

                            NeoButton(title: "", icon: .folder, variant: .secondary, compact: true) {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
                            }
                            .help(t("Показать в Finder", "Reveal in Finder"))
                        }
                    }
                }
            }
        }
    }
}
