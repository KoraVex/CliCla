import SwiftUI

/// Starts a search and turns into “Cancel” while it runs.
struct ScanButton: View {
    let vm: CleanerViewModel
    let scan: CleanerViewModel.ManualScan
    let title: String
    let running: Bool
    var icon: NeoGlyph = .refresh
    var variant: NeoButtonVariant = .primary
    var disabled = false
    let start: () -> Void

    var body: some View {
        if running {
            let stopping = vm.stopping.contains(scan)
            NeoButton(title: stopping ? L10n.t("Останавливаю…", "Stopping…", lang: vm.language) : L10n.t("Отменить", "Cancel", lang: vm.language),
                      icon: .close, compact: true, disabled: stopping) { vm.cancel(scan) }
        } else {
            NeoButton(title: title, icon: icon, variant: variant, compact: true, disabled: disabled, action: start)
        }
    }
}
