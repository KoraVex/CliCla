import SwiftUI
import CliClaCore

struct LeftoverReviewView: View {
    @Bindable var vm: CleanerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var results: [LeftoverReview]?
    @State private var loading = true
    @State private var reload = 0
    private func t(_ ru: String, _ en: String) -> String { L10n.t(ru, en, lang: vm.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(t("Возможные остатки", "Possible leftovers")).font(NeoTheme.display(21))
                Spacer()
                NeoButton(title: t("Повторить", "Rescan"), compact: true) { reload += 1 }.disabled(loading)
                NeoButton(title: t("Готово", "Done"), compact: true) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(t("Кэши, журналы и HTTP-хранилища. Папка не менялась 30 дней, владелец не найден. Файлы внутри могли измениться. Проверьте владельца в Finder перед любыми действиями.", "Caches, logs and HTTP storage. No known owner and no directory changes for 30 days. Contents may have changed. Verify ownership in Finder."))
                .foregroundStyle(NeoTheme.inkMuted)
            if loading {
                NeoLoading(title: t("Проверяю приложения и пакеты…", "Checking apps and packages…"))
            } else if let results {
                Text(t("Идентификаторы", "Identifiers") + " · \(results.count) · " + ByteFormat.string(results.reduce(0) { $0 + $1.bytes }))
                if results.isEmpty { Text(t("Подходящие папки не найдены.", "No matching folders found.")) }
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(results) { group in
                            NeoRowCard {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(group.id).font(NeoTheme.heading(12.5))
                                    if group.includesHTTPState {
                                        Text(t("Защищённая база HTTP. Может принадлежать встроенному компоненту. Оставьте её на месте.", "Protected HTTP database. An embedded component may own it. Keep in place."))
                                            .font(NeoTheme.micro(11)).foregroundStyle(NeoTheme.inkMuted)
                                    }
                                    ForEach(group.entries) { node in
                                        HStack {
                                            Text((node.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                                            Spacer()
                                            Text(ByteFormat.string(node.allocatedBytes))
                                            NeoButton(title: "Finder", compact: true) {
                                                guard let id = node.scannedIdentity, FileIdentity(path: node.path) == id,
                                                      !vm.orchestrator.ignoreStore.isIgnored(node.path) else { reload += 1; return }
                                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)])
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.trailing, 4).padding(.bottom, 4)
                }
            } else {
                Text(t("Проверка неполная. Проверьте права доступа и список исключений.", "Incomplete check. Check permissions and exclusions."))
            }
            Spacer(minLength: 0)
        }
        .padding(22).frame(width: 640, height: 450)
        .foregroundStyle(NeoTheme.ink).neoSheet()
        .task(id: reload) {
            loading = true
            let ignore = vm.orchestrator.ignoreStore
            let job = Task.detached(priority: .utility) { LeftoverReview.discover(ignore: ignore) }
            let value = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled else { return }
            results = value
            loading = false
        }
    }
}
