import AppKit
import CliClaCore
import SwiftUI

struct SimilarFilesView: View {
    @Bindable var vm: CleanerViewModel
    @State private var confirming = false
    private var model: SimilarModel { vm.similar }

    private func t(_ ru: String, _ en: String) -> String { L10n.t(ru, en, lang: vm.language) }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
        panel.prompt = t("Сравнить", "Compare")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            model.start(url)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            NeoPageHeader(glyph: .duplicates, title: t("Похожие файлы", "Similar files"),
                subtitle: t("Серии снимков, пережатые копии и версии текстов. Сравнение идёт на этом Mac.",
                            "Photo bursts, recompressed copies and text versions. Compared on this Mac."),
                metric: model.groups.isEmpty ? nil : "\(model.groups.count) · " + ByteFormat.string(model.groups.reduce(0) { $0 + $1.extraBytes }),
                accent: NeoTheme.cobalt) {
                if model.running {
                    NeoButton(title: t("Отменить", "Cancel"), icon: .close, compact: true) { model.cancel() }
                } else {
                    NeoButton(title: t("Выбрать папку", "Choose folder"), icon: .folder, variant: .primary,
                              compact: true, disabled: vm.isCleaning) { choose() }
                }
            }
            if model.running {
                NeoLoading(title: model.verifying && model.total == 0
                               ? t("macOS готовит распознавание текста. После обновления это занимает до минуты…",
                                   "macOS is preparing text recognition. After an update this takes up to a minute…")
                               : model.verifying ? t("Проверяю совпадения…", "Verifying matches…") : t("Сравниваю файлы…", "Comparing files…"),
                           detail: model.total > 0 ? "\(model.done) / \(model.total)" : (model.folder?.lastPathComponent ?? ""),
                           fraction: model.total > 0 ? Double(model.done) / Double(model.total) : nil)
            } else if let result = model.result, !result.groups.isEmpty {
                selection
                list(result)
                if vm.cleaning != nil { CleaningBar(vm: vm) } else if !model.selected.isEmpty { bar }
            } else {
                empty
            }
        }
        .neoConfirm(t("Перенести в Корзину?", "Move to Trash?"), isPresented: $confirming,
                    confirm: t("В Корзину (\(model.selected.count))", "Move to Trash (\(model.selected.count))"),
                    language: vm.language,
                    message: warning) {
            Task { await vm.trashSimilar() }
        }
    }

    private var warning: String {
        let items = model.selectedItems
        let copies = Set(model.groups.flatMap(\.copies))
        let unique = items.filter { !copies.contains($0.id) }.count
        let names = items.prefix(100).map(\.url.lastPathComponent).joined(separator: "\n")
        return (unique > 0
            ? t("Из них \(unique) не копии: похожи, но отличаются от остающегося файла. ",
                "\(unique) of them are not copies: they look alike but differ from the file that stays. ")
            : t("Все выбранные файлы — проверенные копии. ", "All selected files are verified copies. "))
            + t("В каждой группе останется хотя бы один файл. Из Корзины их можно вернуть.\n\n",
                "At least one file stays in every group. You can restore them from Trash.\n\n")
            + names + (items.count > 100 ? t("\n…и ещё \(items.count - 100)", "\n…and \(items.count - 100) more") : "")
    }

    /// Verified copies and everything alike are separate choices: the second one may hold unique pictures.
    private var selection: some View {
        let copies = Set(model.groups.flatMap(\.copies))
        let rest = Set(model.groups.flatMap { $0.items.dropFirst().map(\.id) })
        return HStack(spacing: 10) {
            Text(t("Копий: \(copies.count) · похожих с отличиями: \(rest.subtracting(copies).count)",
                   "Copies: \(copies.count) · similar with differences: \(rest.subtracting(copies).count)"))
                .font(NeoTheme.heading(13).monospacedDigit())
            Spacer()
            if !copies.isEmpty {
                NeoButton(title: t("Выбрать копии (\(copies.count))", "Select copies (\(copies.count))"), icon: .check, compact: true,
                          disabled: vm.isCleaning || model.selected == copies) { model.clear(); model.groups.forEach(model.selectCopies) }
                    .help(t("Только проверенные копии", "Verified copies only"))
            }
            if rest != copies {
                NeoButton(title: t("Выбрать все похожие (\(rest.count))", "Select all similar (\(rest.count))"), icon: .check, compact: true,
                          disabled: vm.isCleaning || model.selected == rest) { model.clear(); model.groups.forEach(model.selectRest) }
                    .help(t("Всё, кроме первого файла в каждой группе. Среди похожих могут быть неповторимые кадры.",
                            "Everything except the first file of each group. Similar pictures may be unique shots."))
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background(NeoTheme.surfaceInset)
        .overlay(alignment: .bottom) { Rectangle().fill(NeoTheme.border).frame(height: 1.5) }
    }

    private var bar: some View {
        let bytes = model.selectedItems.reduce(Int64(0)) { $0 + $1.bytes }
        return NeoActionBar(title: t("Выбрано: \(model.selected.count)", "Selected: \(model.selected.count)"),
                            detail: ByteFormat.string(bytes)) {
            NeoButton(title: t("Снять выбор", "Clear"), compact: true) { model.clear() }
            NeoButton(title: t("В Корзину", "Move to Trash"), icon: .trash, variant: .danger, compact: true,
                      disabled: vm.isCleaning) { confirming = true }
        }
    }

    private func list(_ result: SimilarScan.Result) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text(summary(result)).font(NeoTheme.micro(11)).foregroundStyle(NeoTheme.inkMuted)
                ForEach(result.groups) { group in
                    NeoPanel(title: group.items[0].url.lastPathComponent,
                             badge: badge(group), accent: NeoTheme.phosphor) {
                        VStack(alignment: .leading, spacing: 12) {
                            if group.kind == .photo {
                                ScrollView(.horizontal, showsIndicators: group.items.count > 5) {
                                    LazyHStack(alignment: .top, spacing: 12) {
                                        ForEach(group.items) { photo($0, in: group) }
                                    }.padding(.bottom, 4)
                                }.frame(height: 216)
                            } else {
                                ForEach(group.items) { text($0, in: group) }
                            }
                            HStack {
                                Text(note(group)).font(NeoTheme.micro(11)).foregroundStyle(NeoTheme.inkMuted)
                                Spacer()
                                if !group.copies.isEmpty {
                                    NeoButton(title: t("Выбрать копии (\(group.copies.count))", "Select copies (\(group.copies.count))"),
                                              icon: .check, compact: true, disabled: vm.isCleaning) { model.selectCopies(group) }
                                }
                                if group.copies.count < group.items.count - 1 {
                                    NeoButton(title: t("Выбрать все, кроме первого", "Select all but the first"),
                                              icon: .check, compact: true, disabled: vm.isCleaning) { model.selectRest(group) }
                                }
                            }
                        }
                    }
                }
            }.padding(18)
        }
    }

    private func badge(_ group: SimilarScan.Group) -> String {
        if group.kind == .text, group.copies.count == group.items.count - 1 { return t("одинаковые тексты", "identical texts") }
        if group.kind == .text { return t("версии текста · от ", "text versions · from ") + "\(group.score)%" }
        if group.copies.count == group.items.count - 1 { return t("копии одного снимка", "copies of one picture") }
        return t("похожи, есть отличия", "similar, not identical")
    }

    private func note(_ group: SimilarScan.Group) -> String {
        if group.kind == .text, group.copies.count < group.items.count - 1 { return t("Тексты различаются. Сравните их перед удалением.", "The texts differ. Compare them before removing.") }
        if group.copies.isEmpty { return t("Откройте снимки перед удалением: детали могут отличаться.", "Open the pictures before removing: details may differ.") }
        let bytes = group.items.filter { group.copies.contains($0.id) }.reduce(Int64(0)) { $0 + $1.bytes }
        return t("Копии: ", "Copies: ") + ByteFormat.string(bytes)
    }

    private func summary(_ result: SimilarScan.Result) -> String {
        (model.folder?.lastPathComponent ?? "") + t(" · проверено ", " · checked ") + "\(result.files)"
            + (result.skipped > 0 ? t(" · пропущено ", " · skipped ") + "\(result.skipped)" : "")
            + (result.limited ? t(" · показана часть папки, достигнут предел", " · partial result, limit reached") : "")
    }

    private var empty: some View {
        let finished = model.result != nil
        return VStack(spacing: 0) {
            NeoEmptyState(glyph: model.failed ? .lock : .duplicates,
                title: model.failed ? t("Папка недоступна", "Folder unavailable")
                    : finished ? t("Похожих файлов нет", "No similar files") : t("Где искать похожие файлы?", "Where to look?"),
                description: model.failed
                    ? t("Выберите папку внутри домашней и проверьте доступ и список исключений.", "Choose a folder inside your home, then check access and exclusions.")
                    : finished ? model.result.map(summary) ?? ""
                    : t("JPG, PNG, HEIC, WebP, TIFF, TXT и Markdown, до 10 000 файлов. Ничего не выбирается без вас.",
                        "JPG, PNG, HEIC, WebP, TIFF, TXT and Markdown, up to 10,000 files. Nothing is selected for you."))
                .frame(maxHeight: 210)
            HStack(spacing: 12) {
                ForEach([("Pictures", t("Изображения", "Pictures")), ("Downloads", t("Загрузки", "Downloads")),
                         ("Desktop", t("Рабочий стол", "Desktop"))], id: \.0) { folder, title in
                    NeoButton(title: title, icon: .folder) {
                        model.start(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(folder))
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func caption(_ item: SimilarScan.Item) -> String {
        (item.kind == .photo ? "\(item.width) × \(item.height) · " : "") + ByteFormat.string(item.bytes)
    }

    private func photo(_ item: SimilarScan.Item, in group: SimilarScan.Group) -> some View {
        let chosen = model.selected.contains(item.id)
        let best = item.id == group.items[0].id
        return VStack(alignment: .leading, spacing: 5) {
            Button { model.toggle(item, in: group) } label: {
                Thumbnail(url: item.url).frame(width: 168, height: 122).clipped()
                    .overlay { if chosen { NeoTheme.violet.opacity(0.35) } }
                    .overlay(Rectangle().strokeBorder(chosen ? NeoTheme.violet : NeoTheme.border, lineWidth: chosen ? 4 : 2))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHidden(true)
            .overlay(alignment: .topLeading) {
                NeoCheckbox(label: item.url.lastPathComponent, isChecked: chosen) { model.toggle(item, in: group) }.padding(7)
            }
            .overlay(alignment: .topTrailing) { if best { keepBadge(group).padding(7) } }
            Text(item.url.lastPathComponent).font(NeoTheme.body(12, weight: .bold)).lineLimit(1).truncationMode(.middle)
            Text(caption(item)).font(NeoTheme.micro(10.5)).foregroundStyle(NeoTheme.inkMuted).lineLimit(1)
            HStack(spacing: 7) { tools(item) }
        }
        .frame(width: 168).help(item.url.path)
    }

    private func text(_ item: SimilarScan.Item, in group: SimilarScan.Group) -> some View {
        let chosen = model.selected.contains(item.id)
        return NeoRowCard(accentBar: item.id == group.items[0].id ? NeoTheme.phosphor : NeoTheme.slate, isSelected: chosen) {
            HStack(spacing: 10) {
                NeoCheckbox(label: item.url.lastPathComponent, isChecked: chosen) { model.toggle(item, in: group) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.url.lastPathComponent).font(NeoTheme.heading(13)).lineLimit(1)
                    Text(item.modified.formatted(.dateTime.day().month().year().hour().minute().locale(vm.language.locale)) + " · " + caption(item))
                        .font(NeoTheme.micro(11)).foregroundStyle(NeoTheme.inkMuted)
                }
                Spacer()
                if item.id == group.items[0].id { keepBadge(group) }
                tools(item)
            }
        }.help(item.url.path)
    }

    private func keepBadge(_ group: SimilarScan.Group) -> some View {
        let first = group.items[0]
        let largest = group.items.dropFirst().allSatisfy { ($0.pixels, $0.bytes) < (first.pixels, first.bytes) }
        return Text(group.kind == .text ? t("Новее", "Newer") : largest ? t("Крупнее", "Largest") : t("Оставить", "Keep")).font(NeoTheme.label(11)).foregroundStyle(.black)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(NeoTheme.mint).overlay(Rectangle().strokeBorder(.black, lineWidth: 1.5))
    }

    @ViewBuilder private func tools(_ item: SimilarScan.Item) -> some View {
        NeoButton(title: "", icon: .eye, compact: true) { vm.quickLook(path: item.id) }
            .help(t("Быстрый просмотр", "Quick Look"))
        NeoButton(title: "", icon: .folder, compact: true) {
            guard FileIdentity(path: item.id) == item.identity else { return }
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        }.help(t("Показать в Finder", "Reveal in Finder"))
    }
}

/// Decoded only while visible. The scan itself keeps no images in memory.
private struct Thumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Rectangle().fill(NeoTheme.surfaceInset)
            if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() }
        }
        .task(id: url) {
            let url = url
            image = await Task.detached(priority: .utility) {
                CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { SimilarScan.thumbnail($0, 380) }
            }.value
        }
    }
}
