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
            .filter { selectedPaths.contains($0.path) }
    }

    var body: some View {
        let totalReclaimable = vm.duplicateGroups.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        let selectedBytes = selectedItems.reduce(Int64(0)) { $0 + $1.sizeBytes }

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("Поиск точных дубликатов (SHA-256)", "Exact Duplicates Finder (SHA-256)"))
                            .font(.headline)
                        Text(t(
                            "3-ступенчатая проверка (размер → 4 КБ хэш → полный SHA-256). 100% локально; старейшая копия помечена «Оставить».",
                            "3-stage verification (size → 4 KB hash → full SHA-256). 100% local; oldest copy is marked \"Keep\"."
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task {
                            await vm.scanDuplicates()
                            selectedPaths.removeAll()
                        }
                    } label: {
                        Label(
                            vm.isScanningDuplicates ? t("Ищу дубликаты...", "Scanning...") : t("Найти дубликаты", "Find Duplicates"),
                            systemImage: "doc.on.doc"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isScanningDuplicates)
                }

                if !vm.duplicateGroups.isEmpty {
                    HStack(spacing: 10) {
                        Text(t(
                            "Групп: \(vm.duplicateGroups.count) • Можно освободить: \(ByteFormat.string(totalReclaimable))",
                            "Groups: \(vm.duplicateGroups.count) • Reclaimable: \(ByteFormat.string(totalReclaimable))"
                        ))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)

                        Spacer()

                        Button(t("Выбрать все копии", "Select All Copies")) {
                            let copies = vm.duplicateGroups
                                .flatMap(\.files)
                                .filter { !$0.isSuggestedKeep }
                                .map(\.path)
                            selectedPaths = Set(copies)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(t("Снять выбор", "Clear")) {
                            selectedPaths.removeAll()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(selectedPaths.isEmpty)

                        Button(role: .destructive) {
                            if vm.isDryRun {
                                Task {
                                    await vm.trashDuplicates(selectedItems)
                                    selectedPaths.removeAll()
                                }
                            } else {
                                showConfirmBatchTrash = true
                            }
                        } label: {
                            Label(
                                vm.isDryRun
                                    ? "Dry-Run (\(selectedItems.count))"
                                    : t("В Корзину (\(selectedItems.count) • \(ByteFormat.string(selectedBytes)))", "Trash (\(selectedItems.count) • \(ByteFormat.string(selectedBytes)))"),
                                systemImage: "trash"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(vm.isDryRun ? .blue : .red)
                        .controlSize(.small)
                        .disabled(selectedItems.isEmpty || vm.isCleaning)
                    }
                }
            }
            .padding(16)

            Divider()

            if vm.duplicateGroups.isEmpty && !vm.isScanningDuplicates {
                ContentUnavailableView(
                    t("Дубликаты не найдены", "No Duplicates Found"),
                    systemImage: "doc.on.doc",
                    description: Text(t(
                        "Нажмите «Найти дубликаты», чтобы проверить личные папки на побайтовые копии ≥ 1 МБ.",
                        "Click \"Find Duplicates\" to scan user folders for byte-for-byte copies ≥ 1 MB."
                    ))
                )
            } else {
                List {
                    ForEach(vm.duplicateGroups) { group in
                        Section {
                            ForEach(group.files) { file in
                                HStack(spacing: 10) {
                                    Button {
                                        if selectedPaths.contains(file.path) {
                                            selectedPaths.remove(file.path)
                                        } else {
                                            selectedPaths.insert(file.path)
                                        }
                                    } label: {
                                        Image(systemName: selectedPaths.contains(file.path) ? "checkmark.square.fill" : "square")
                                            .foregroundStyle(selectedPaths.contains(file.path) ? Color.accentColor : .secondary)
                                    }
                                    .buttonStyle(.plain)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(file.name).font(.subheadline.weight(.medium))
                                            if file.isSuggestedKeep {
                                                Text(t("Оставить", "Keep"))
                                                    .font(.caption2.bold())
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1)
                                                    .background(.green.opacity(0.18), in: Capsule())
                                                    .foregroundStyle(.green)
                                            }
                                        }
                                        Text(file.path)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .textSelection(.enabled)
                                    }

                                    Spacer()

                                    Button {
                                        vm.quickLook(path: file.path)
                                    } label: {
                                        Image(systemName: "eye")
                                    }
                                    .buttonStyle(.borderless)
                                    .help(t("Быстрый просмотр (Quick Look)", "Quick Look"))

                                    Button {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
                                    } label: {
                                        Image(systemName: "folder")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        } header: {
                            HStack {
                                Text("\(group.files.first?.name ?? "File") — \(group.files.count) \(t("копии", "copies"))")
                                Spacer()
                                Text("\(ByteFormat.string(group.fileSizeBytes)) \(t("каждая", "each")) • \(t("экономия", "save")) \(ByteFormat.string(group.reclaimableBytes))")
                                    .font(.caption.monospacedDigit())
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle(t("Дубликаты", "Duplicates"))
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
