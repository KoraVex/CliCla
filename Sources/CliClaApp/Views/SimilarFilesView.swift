import SwiftUI
import CliClaCore

struct SimilarFilesView: View {
    let language: AppLanguage
    @State private var folder: URL?
    @State private var result: SimilarScan.Result?
    @State private var request = 0
    @State private var running = false
    @State private var failed = false

    private func t(_ ru: String, _ en: String) -> String { L10n.t(ru, en, lang: language) }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
        panel.prompt = t("Сравнить", "Compare")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            result = nil
            failed = false
            folder = url
            request += 1
            running = true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            NeoPageHeader(glyph: .duplicates, title: t("Похожие файлы", "Similar files"),
                subtitle: t("Снимки и версии текстов · локально · только просмотр", "Photos and text versions · on device · read only"),
                metric: result.map { t("Пар ", "Pairs ") + String($0.pairs.count) }, accent: NeoTheme.cobalt) {
                NeoButton(title: running ? t("Отменить", "Cancel") : t("Выбрать папку", "Choose folder"),
                          icon: .folder, variant: .primary, compact: true) {
                    if running { running = false; folder = nil; request += 1 } else { choose() }
                }
            }
            if running {
                ProgressView(t("Сравнение файлов…", "Comparing files…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let result {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        NeoPanel(title: folder?.lastPathComponent, badge: t("Файлов ", "Files ") + String(result.files), accent: NeoTheme.cobalt) {
                            Text(t("Сходство по цветам и расположению деталей или общим фразам. Точные копии исключены. Пропущено: ", "Similarity by color and layout or common phrases. Exact copies excluded. Skipped: ") + String(result.skipped) +
                                (result.limited ? t(" · Достигнут лимит. Выберите папку поменьше.", " · Limit reached. Choose a smaller folder.") : ""))
                                .font(NeoTheme.micro(11)).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if result.pairs.isEmpty {
                            Text(t("Похожих пар не найдено", "No similar pairs found")).font(NeoTheme.heading(15))
                        }
                        ForEach(result.pairs.indices, id: \.self) { i in
                            let pair = result.pairs[i]
                            NeoPanel(title: t("Сходство ", "Similarity ") + String(pair.score) + "%",
                                     badge: pair.left.preview == nil ? t("ТЕКСТ", "TEXT") : t("СНИМКИ", "IMAGES"),
                                     accent: NeoTheme.phosphor) {
                                HStack(spacing: 16) {
                                    card(pair.left)
                                    Rectangle().fill(NeoTheme.borderSubtle).frame(width: 1)
                                    card(pair.right)
                                }
                            }
                        }
                    }.padding(18)
                }
            } else {
                NeoEmptyState(glyph: .duplicates,
                    title: failed ? t("Папка недоступна", "Folder unavailable") : t("Сравнить версии", "Compare versions"),
                    description: failed ? t("Выберите локальную папку внутри домашней. Проверьте доступ и список исключений.", "Choose a local folder inside your home. Check access and exclusions.") :
                        t("Выберите папку внутри домашней. JPG, PNG, HEIC и WebP до 24 МБ, TXT и Markdown до 256 КиБ от 20 слов. До 1 200 файлов и 100 пар. Содержимое остаётся на Mac.", "Choose a folder inside your home. JPG, PNG, HEIC and WebP up to 24 MB, TXT and Markdown up to 256 KiB from 20 words. Up to 1,200 files and 100 pairs. Contents stay on this Mac."))
            }
        }
        .task(id: request) {
            guard running, let folder else { return }
            let worker = Task.detached(priority: .userInitiated) { try SimilarScan.run(folder) }
            do {
                let report = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                if !Task.isCancelled { result = report }
            } catch {
                if !Task.isCancelled { failed = true }
            }
            if !Task.isCancelled { running = false; if failed { self.folder = nil } }
        }
    }

    private func card(_ item: SimilarScan.Item) -> some View {
        VStack(spacing: 7) {
            if let cg = item.preview {
                Image(decorative: cg, scale: 1).resizable().scaledToFit().frame(height: 110)
            }
            Text(item.url.lastPathComponent).font(NeoTheme.heading(13)).lineLimit(1).truncationMode(.middle)
            Text(item.details + " · " + ByteFormat.string(item.bytes)).font(NeoTheme.micro(11))
            Text(item.url.deletingLastPathComponent().lastPathComponent).font(NeoTheme.micro(10)).foregroundStyle(NeoTheme.inkMuted).lineLimit(1)
            NeoButton(title: "Finder", icon: .folder, compact: true) {
                guard FileIdentity(path: item.url.path) == item.identity else { return }
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }.frame(maxWidth: .infinity).help(item.url.path)
    }
}
