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
    var body: some View {
        VStack(spacing: 0) {
            NeoModes(labels: [t("Точные копии", "Exact duplicates"), t("Похожие файлы", "Similar files")], second: $similar)
                .disabled(vm.isScanningDuplicates || vm.isCleaning)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.top, 12)
            if similar { SimilarFilesView(language: vm.language) } else { exact }
        }
    }

    @ViewBuilder private var exact: some View {
        let totalReclaimable = vm.duplicateGroups.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        let selectedBytes = selectedItems.reduce(Int64(0)) { $0 + $1.sizeBytes }

        VStack(spacing: 0) {
            NeoPageHeader(
                glyph: .duplicates,
                title: t("Дубликаты", "Exact Duplicates"),
                subtitle: t(
                    "Локальный SHA-256 от 1 МиБ. Объём повторов не гарантирует экономию на APFS.",
                    "Local SHA-256 from 1 MiB. Duplicate size may differ from APFS savings."
                ),
                metric: vm.duplicateGroups.isEmpty ? nil : "\(vm.duplicateGroups.count) · \(ByteFormat.string(totalReclaimable))",
                accent: NeoTheme.cobalt
            ) {
                NeoButton(
                    title: vm.isScanningDuplicates ? t("ПОИСК...", "SCANNING...") : t("НАЙТИ ДУБЛИКАТЫ", "FIND DUPLICATES"),
                    icon: .duplicates,
                    variant: .primary,
                    compact: true,
                    disabled: vm.isScanningDuplicates || vm.isCleaning
                ) {
                    Task {
                        await vm.scanDuplicates()
                        selectedPaths.removeAll()
                    }
                }
            }

            HStack {
                Toggle(t("Вся домашняя папка", "Entire home folder"), isOn: $vm.extendedDuplicates)
                    .disabled(vm.isScanningDuplicates || vm.isCleaning)
                    .onChange(of: vm.extendedDuplicates) { _, _ in
                        vm.duplicateGroups = []
                        vm.completedDuplicateScan = false
                        selectedPaths.removeAll()
                    }
                Spacer()
                Text(vm.extendedDuplicates
                     ? t("Включая кэши и пакеты · только просмотр", "Includes caches and packages · read only")
                     : t("6 личных папок · глубина 8 · до 150 групп", "6 user folders · depth 8 · up to 150 groups"))
                    .font(NeoTheme.micro(11))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)

            if !vm.duplicateGroups.isEmpty && !vm.extendedDuplicates {
                HStack(spacing: 10) {
                    Text(t(
                        "ПОВТОРЫ: \(ByteFormat.string(totalReclaimable))",
                        "DUPLICATED: \(ByteFormat.string(totalReclaimable))"
                    ))
                    .font(NeoTheme.label(11).monospacedDigit())
                    .foregroundStyle(NeoTheme.inkMuted)

                    Spacer()

                    NeoButton(title: t("ВЫБРАТЬ КОПИИ", "SELECT COPIES"), variant: .secondary, compact: true) {
                        let copies = vm.duplicateGroups
                            .flatMap(\.files)
                            .filter { !$0.isSuggestedKeep && !$0.isReadOnly }
                            .map(\.path)
                        selectedPaths = Set(copies)
                    }

                    NeoButton(title: t("СНЯТЬ", "CLEAR"), variant: .secondary, compact: true, disabled: selectedPaths.isEmpty) {
                        selectedPaths.removeAll()
                    }

                    NeoButton(
                        title: t("В КОРЗИНУ (\(selectedItems.count) · \(ByteFormat.string(selectedBytes)))", "TRASH (\(selectedItems.count) · \(ByteFormat.string(selectedBytes)))"),
                        icon: .trash,
                        variant: .danger,
                        compact: true,
                        disabled: selectedItems.isEmpty || vm.isCleaning
                    ) {
                        showConfirmBatchTrash = true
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
            }

            if vm.duplicateGroups.isEmpty && vm.isScanningDuplicates {
                ProgressView(t("Поиск…", "Searching…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.duplicateGroups.isEmpty {
                NeoEmptyState(
                    glyph: .duplicates,
                    title: vm.completedDuplicateScan
                        ? t("В доступной области копий не найдено", "No matches in accessible files")
                        : t("Поиск одинаковых файлов", "Find identical files"),
                    description: t(
                        "Пропускаются облачные заглушки, симлинки и другие тома. Обычный поиск исключает пакеты и сборки.",
                        "Cloud placeholders, symlinks and other volumes are skipped. Standard mode excludes packages and builds."
                    )
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(vm.duplicateGroups) { group in
                            NeoPanel(
                                title: "\(group.files.first?.name ?? t("ФАЙЛ", "FILE")) · \(group.files.count) \(t("КОПИИ", "COPIES"))",
                                badge: "\(ByteFormat.string(group.fileSizeBytes)) · \(t("ПОВТОРЫ", "DUPLICATED")) \(ByteFormat.string(group.reclaimableBytes))",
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
                                                    } else if group.files.contains(where: { $0.path != file.path && !selectedPaths.contains($0.path) }) {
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
                                                                   ? t("СЛУЖЕБНЫЙ", "MANAGED")
                                                                   : t("ПРОСМОТР", "READ ONLY"), color: NeoTheme.slate)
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
                    .padding(18)
                }
            }
        }
        .alert(t("Перенести выбранные дубликаты в Корзину?", "Move selected duplicates to Trash?"), isPresented: $showConfirmBatchTrash) {
            Button(t("Отмена", "Cancel"), role: .cancel) {}
            Button(t("В Корзину (\(selectedItems.count))", "Move to Trash (\(selectedItems.count))"), role: .destructive) {
                Task {
                    await vm.trashDuplicates(selectedItems)
                    selectedPaths.removeAll()
                }
            }
        } message: {
            Text(t(
                "Выбранные копии (\(ByteFormat.string(selectedBytes))) будут перенесены в Корзину (можно восстановить).",
                "Selected copies (\(ByteFormat.string(selectedBytes))) will be moved to Trash (recoverable)."
            ))
        }
    }
}
