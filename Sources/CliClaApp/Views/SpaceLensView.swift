import SwiftUI
import AppKit
import CliClaCore

struct SpaceLensView: View {
    @Bindable var vm: CleanerViewModel
    @State private var listOnly = false
    @State private var pending: [SpaceLensEntry] = []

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
                    "Три уровня вложенности сразу. Площадь показывает место на диске.",
                    "Three levels at once. Area shows the space used on disk."
                ),
                metric: vm.spaceLensEntries.isEmpty ? nil : "\(vm.spaceLensEntries.count) · \(ByteFormat.string(totalShown))",
                accent: NeoTheme.cobalt
            ) {
                NeoButton(
                    title: t("Наверх", "Up"),
                    icon: .arrowUp,
                    variant: .secondary,
                    compact: true,
                    disabled: vm.spaceLensPath == "/"
                ) {
                    vm.spaceLensGoUp()
                }

                NeoButton(
                    title: t("Обновить", "Refresh"),
                    icon: .refresh,
                    variant: .primary,
                    compact: true,
                    disabled: vm.isScanningSpaceLens
                ) {
                    Task { await vm.inspectSpaceLens(path: vm.spaceLensPath, refresh: true) }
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
                if vm.isScanningSpaceLens && !vm.spaceLensEntries.isEmpty {
                    NeoProgressBar(fraction: nil).frame(width: 90, height: 12).padding(.trailing, 21)
                        .accessibilityLabel(t("Уточняю размеры", "Refining sizes"))
                }
            }
            .background(NeoTheme.surfaceInset)
            .overlay(
                VStack {
                    Spacer()
                    Rectangle().fill(NeoTheme.border).frame(height: 1.5)
                }
            )

            if vm.isScanningSpaceLens && vm.spaceLensEntries.isEmpty {
                NeoLoading(title: t("Измеряю папки…", "Measuring folders…"),
                           detail: (vm.spaceLensPath as NSString).abbreviatingWithTildeInPath)
            } else if vm.spaceLensEntries.isEmpty {
                NeoEmptyState(
                    glyph: .grid,
                    title: t("Крупных элементов нет (≥ 1 МБ)", "No Large Items (≥ 1 MB)"),
                    description: vm.spaceLensPath
                )
            } else {
                GeometryReader { area in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if !listOnly {
                            SpaceTiles(entries: vm.spaceLensEntries, language: vm.language,
                                       picked: Set(vm.lensBasket.map(\.path)),
                                       open: { entry in
                                           if entry.isDirectory { Task { await vm.inspectSpaceLens(path: entry.path) } }
                                           else { vm.explainFile(entry.path) }
                                       },
                                       pick: { vm.toggleBasket($0) },
                                       explain: { vm.explainFile($0.path) },
                                       showAll: { listOnly = true })
                                .frame(height: max(300, area.size.height - 54))
                                .padding(.bottom, 14)
                        }
                        ForEach(vm.spaceLensEntries) { entry in
                            let barColor = entry.isDirectory ? NeoTheme.cobalt : NeoTheme.amber
                            let picked = vm.lensBasket.contains { $0.path == entry.path }
                            let locked = !SafetyGuard().isPathSafeToMutate(entry.path).safe
                            NeoRowCard(accentBar: barColor, isSelected: picked) {
                                HStack(spacing: 12) {
                                    NeoCheckbox(label: entry.name, isChecked: picked, disabled: locked) { vm.toggleBasket(entry) }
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
                                        disabled: vm.isCleaning || locked
                                    ) {
                                        pending = [entry]
                                    }
                                    .help(locked ? t("Папка защищена. Выберите объекты внутри.", "Protected folder. Pick items inside.")
                                                 : t("Перенести в Корзину", "Move to Trash"))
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
            if !vm.lensBasket.isEmpty { basket }
        }
        .task {
            if vm.spaceLensEntries.isEmpty {
                await vm.inspectSpaceLens(path: vm.spaceLensPath)
            }
        }
        .neoConfirm(t("Перенести в Корзину?", "Move to Trash?"), isPresented: Binding(
            get: { !pending.isEmpty }, set: { if !$0 { pending = [] } }),
            confirm: t("В Корзину", "Move to Trash") + " (\(ByteFormat.string(pending.reduce(0) { $0 + $1.allocatedBytes })))",
            language: vm.language, message: pending.map(\.path).joined(separator: "\n")) {
            let targets = pending
            Task { await vm.trashLensItems(targets) }
        }
    }

    private var basket: some View {
        let bytes = vm.lensBasket.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        return NeoActionBar(title: t("В сборщике: \(vm.lensBasket.count) · ", "Collected: \(vm.lensBasket.count) · ") + ByteFormat.string(bytes),
                            detail: vm.lensBasket.map(\.name).joined(separator: ", ")) {
            NeoButton(title: t("Очистить сборщик", "Empty collector"), compact: true) { vm.clearBasket() }
            NeoButton(title: t("В Корзину", "Move to Trash"), icon: .trash, variant: .danger, compact: true,
                      disabled: vm.isCleaning) { pending = vm.lensBasket }
        }
    }
}
