import SwiftUI
import AppKit
import CliClaCore

struct SpaceLensView: View {
    @Bindable var vm: CleanerViewModel
    @State private var entryPendingTrash: SpaceLensEntry?

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    private var breadcrumbs: [(title: String, path: String)] {
        let home = NSHomeDirectory()
        let current = vm.spaceLensPath
        if current == home {
            return [("~", home)]
        }
        var crumbs: [(String, String)] = []
        if current.hasPrefix(home + "/") {
            crumbs.append(("~", home))
            let rel = String(current.dropFirst(home.count + 1))
            var accum = home
            for part in rel.split(separator: "/").map(String.init) {
                accum = (accum as NSString).appendingPathComponent(part)
                crumbs.append((part, accum))
            }
        } else {
            crumbs.append(("/", "/"))
            var accum = "/"
            for part in current.split(separator: "/").map(String.init) {
                accum = (accum as NSString).appendingPathComponent(part)
                crumbs.append((part, accum))
            }
        }
        return crumbs
    }

    var body: some View {
        let totalShown = vm.spaceLensEntries.reduce(Int64(0)) { $0 + $1.allocatedBytes }

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("Space Lens — интерактивная карта папок", "Space Lens — Interactive Folder Map"))
                            .font(.headline)
                        Text(t(
                            "Кликните по любой папке, чтобы провалиться внутрь и найти самые тяжёлые директории.",
                            "Click any folder to drill down and pinpoint the heaviest directories."
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        vm.spaceLensGoUp()
                    } label: {
                        Label(t("Наверх", "Up"), systemImage: "arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .disabled(vm.spaceLensPath == "/" || vm.isScanningSpaceLens)

                    Button {
                        Task { await vm.inspectSpaceLens(path: vm.spaceLensPath) }
                    } label: {
                        Label(
                            vm.isScanningSpaceLens ? t("Сканирую...", "Scanning...") : t("Обновить", "Refresh"),
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isScanningSpaceLens)
                }

                // Breadcrumb bar
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Button(crumb.title) {
                                Task { await vm.inspectSpaceLens(path: crumb.path) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Spacer(minLength: 12)
                        Text("\(vm.spaceLensEntries.count) • \(ByteFormat.string(totalShown))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)

            Divider()

            if vm.spaceLensEntries.isEmpty && !vm.isScanningSpaceLens {
                ContentUnavailableView(
                    t("Нет крупных элементов (≥ 1 МБ)", "No Large Items (≥ 1 MB)"),
                    systemImage: "circle.hexagongrid",
                    description: Text(vm.spaceLensPath)
                )
            } else {
                List(vm.spaceLensEntries) { entry in
                    HStack(spacing: 12) {
                        Image(systemName: entry.isDirectory ? "folder.fill" : "doc.fill")
                            .font(.title3)
                            .foregroundStyle(entry.isDirectory ? .blue : .secondary)
                            .frame(width: 24)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(entry.name)
                                    .font(.headline)
                                    .lineLimit(1)
                                Spacer()
                                Text(String(format: "%.1f%%", entry.shareOfParent * 100))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(ByteFormat.string(entry.allocatedBytes))
                                    .font(.headline.monospacedDigit())
                                    .frame(minWidth: 78, alignment: .trailing)
                            }

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(.secondary.opacity(0.14))
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(entry.isDirectory ? Color.blue.opacity(0.75) : Color.orange.opacity(0.75))
                                        .frame(width: max(3, geo.size.width * min(1.0, entry.shareOfParent)))
                                }
                            }
                            .frame(height: 6)
                        }

                        if entry.isDirectory {
                            Button {
                                Task { await vm.inspectSpaceLens(path: entry.path) }
                            } label: {
                                Label(t("Открыть", "Open"), systemImage: "chevron.right")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                        }

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)])
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)
                        .help(t("Показать в Finder", "Reveal in Finder"))

                        Button(role: .destructive) {
                            entryPendingTrash = entry
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(vm.isDryRun ? .blue : .red)
                        .disabled(vm.isCleaning)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        if entry.isDirectory {
                            Task { await vm.inspectSpaceLens(path: entry.path) }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Space Lens")
        .task {
            if vm.spaceLensEntries.isEmpty {
                await vm.inspectSpaceLens(path: vm.spaceLensPath)
            }
        }
        .alert(t("Перенести объект в Корзину?", "Move item to Trash?"), isPresented: Binding(
            get: { entryPendingTrash != nil },
            set: { if !$0 { entryPendingTrash = nil } }
        )) {
            Button(t("Отмена", "Cancel"), role: .cancel) { entryPendingTrash = nil }
            if let entry = entryPendingTrash {
                Button(
                    vm.isDryRun ? "Dry-Run" : t("В Корзину (\(ByteFormat.string(entry.allocatedBytes)))", "Move to Trash (\(ByteFormat.string(entry.allocatedBytes)))"),
                    role: .destructive
                ) {
                    Task {
                        await vm.trashSpaceLensEntry(entry)
                        entryPendingTrash = nil
                    }
                }
            }
        } message: {
            if let entry = entryPendingTrash {
                Text("\(entry.path)")
            }
        }
    }
}
