import SwiftUI
import AppKit
import CliClaCore

struct SpaceLensView: View {
    @Bindable var vm: CleanerViewModel
    @State private var listOnly = false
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
            NeoPageHeader(
                glyph: .grid,
                title: t("Карта папок", "Space Lens"),
                subtitle: t(
                    "От 1 МиБ · площадь по размеру на диске. Нажмите плитку папки, чтобы войти.",
                    "From 1 MiB · area shows disk usage. Click a folder tile to explore."
                ),
                metric: vm.spaceLensEntries.isEmpty ? nil : "\(vm.spaceLensEntries.count) · \(ByteFormat.string(totalShown))",
                accent: NeoTheme.cobalt
            ) {
                NeoButton(
                    title: t("НАВЕРХ", "UP"),
                    icon: .arrowUp,
                    variant: .secondary,
                    compact: true,
                    disabled: vm.spaceLensPath == "/" || vm.isScanningSpaceLens
                ) {
                    vm.spaceLensGoUp()
                }

                NeoButton(
                    title: vm.isScanningSpaceLens ? t("СКАН...", "SCAN...") : t("Обновить", "Refresh"),
                    icon: .refresh,
                    variant: .primary,
                    compact: true,
                    disabled: vm.isScanningSpaceLens
                ) {
                    Task { await vm.inspectSpaceLens(path: vm.spaceLensPath) }
                }
            }

            HStack {
            NeoModes(labels: [t("Карта", "Map"), t("Список", "List")], second: $listOnly).padding(.leading, 18)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                        if idx > 0 {
                            NeoIcon(glyph: .chevronRight, size: 10, color: NeoTheme.inkMuted)
                        }
                        let isLast = idx == breadcrumbs.count - 1
                        Button(crumb.title) {
                            Task { await vm.inspectSpaceLens(path: crumb.path) }
                        }
                        .buttonStyle(.plain)
                        .font(NeoTheme.label(11))
                        .foregroundStyle(isLast ? NeoTheme.surface : NeoTheme.ink)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(isLast ? NeoTheme.ink : NeoTheme.surface)
                        .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 1.5))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
            }
            }
            .background(NeoTheme.surfaceInset)
            .overlay(
                VStack {
                    Spacer()
                    Rectangle().fill(NeoTheme.border).frame(height: 1.5)
                }
            )

            if vm.isScanningSpaceLens {
                ProgressView(t("Поиск…", "Searching…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.spaceLensEntries.isEmpty {
                NeoEmptyState(
                    glyph: .grid,
                    title: t("Крупных элементов нет (≥ 1 МБ)", "No Large Items (≥ 1 MB)"),
                    description: vm.spaceLensPath
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if !listOnly {
                            SpaceTiles(entries: vm.spaceLensEntries, other: t("Остальные", "Others")) { entry in
                                guard let entry else { listOnly = true; return }
                                if entry.isDirectory {
                                    Task { await vm.inspectSpaceLens(path: entry.path) }
                                } else { vm.explainFile(entry.path) }
                            }
                            .padding(.bottom, 6)
                        }
                        ForEach(vm.spaceLensEntries) { entry in
                            let barColor = entry.isDirectory ? NeoTheme.cobalt : NeoTheme.amber
                            NeoRowCard(accentBar: barColor) {
                                HStack(spacing: 12) {
                                    NeoIcon(
                                        glyph: entry.isDirectory ? .folder : .fileHeavy,
                                        size: 16,
                                        color: barColor
                                    )

                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 8) {
                                            Text(entry.name)
                                                .font(NeoTheme.heading(13))
                                                .foregroundStyle(NeoTheme.ink)
                                                .lineLimit(1)
                                            Spacer()
                                            Text(String(format: "%.1f%%", entry.shareOfParent * 100))
                                                .font(NeoTheme.micro(10.5).monospacedDigit())
                                                .foregroundStyle(NeoTheme.inkMuted)
                                            Text(ByteFormat.string(entry.allocatedBytes))
                                                .font(NeoTheme.heading(13).monospacedDigit())
                                                .foregroundStyle(NeoTheme.ink)
                                                .frame(minWidth: 78, alignment: .trailing)
                                        }

                                        // Crisp Neo Bar
                                        GeometryReader { geo in
                                            ZStack(alignment: .leading) {
                                                Rectangle()
                                                    .fill(NeoTheme.surfaceInset)
                                                    .overlay(Rectangle().strokeBorder(NeoTheme.borderSubtle, lineWidth: 1))
                                                Rectangle()
                                                    .fill(barColor)
                                                    .frame(width: max(3, geo.size.width * min(1.0, entry.shareOfParent)))
                                            }
                                        }
                                        .frame(height: 8)
                                    }

                                    if entry.isDirectory {
                                        NeoButton(title: "", icon: .chevronRight, variant: .secondary, compact: true) {
                                            Task { await vm.inspectSpaceLens(path: entry.path) }
                                        }
                                        .help(t("Открыть папку", "Open folder"))
                                    }

                                    InsightButton(language: vm.language) { vm.explainFile(entry.path) }
                                    NeoButton(title: "", icon: .folder, variant: .secondary, compact: true) {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)])
                                    }
                                    .help(t("Показать в Finder", "Reveal in Finder"))

                                    NeoButton(
                                        title: "",
                                        icon: .trash,
                                        variant: .danger,
                                        compact: true,
                                        disabled: vm.isCleaning
                                    ) {
                                        entryPendingTrash = entry
                                    }
                                    .help(t("Перенести в Корзину", "Move to Trash"))
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                if entry.isDirectory {
                                    Task { await vm.inspectSpaceLens(path: entry.path) }
                                }
                            }
                        }
                    }
                    .padding(18)
                }
            }
        }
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
                    t("В Корзину (\(ByteFormat.string(entry.allocatedBytes)))", "Move to Trash (\(ByteFormat.string(entry.allocatedBytes)))"),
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
                Text(entry.path)
            }
        }
    }
}
