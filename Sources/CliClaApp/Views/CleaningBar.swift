import SwiftUI

/// Replaces the selection bar while a batch is checked and moved: a long removal must not look frozen.
struct CleaningBar: View {
    let vm: CleanerViewModel

    var body: some View {
        if let now = vm.cleaning {
            NeoActionBar(title: now.checking ? L10n.t("Проверяю файлы…", "Checking files…", lang: vm.language)
                                             : L10n.t("Переношу в Корзину…", "Moving to Trash…", lang: vm.language),
                         detail: now.detail) {
                NeoProgressBar(fraction: now.fraction).frame(width: 180, height: 14)
                NeoButton(title: now.stopping ? L10n.t("Останавливаю…", "Stopping…", lang: vm.language) : L10n.t("Остановить", "Stop", lang: vm.language),
                          icon: .close, compact: true, disabled: now.stopping) { vm.stopCleaning() }
            }
        }
    }
}
