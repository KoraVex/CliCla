import AppKit
import CliClaCore
import Foundation

// MARK: - Trash: size, restoring, emptying
extension CleanerViewModel {
    public func refreshTrashSize() async {
        let disk = orchestrator.scanner
        let path = NSHomeDirectory() + "/.Trash"
        trashSizeBytes = await Task.detached(priority: .utility) { disk.measurePath(path)?.allocatedBytes ?? 0 }.value
    }

    public func revealTrash() {
        NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"))
    }

    func refreshRestorable() async {
        trashRecords = await orchestrator.executor.trashHistory.records()
    }

    func restore(_ record: TrashRecord) async {
        guard !isCleaning, !isScanning else { return }
        do {
            try await orchestrator.executor.trashHistory.restore(record)
            let name = (record.path as NSString).lastPathComponent
            statusMessage = L10n.t("Возвращено: \(name). Обновите результаты.", "Restored: \(name). Rescan to update results.", lang: language)
            lastCleanupResults.removeAll { $0.path == record.path }
        } catch {
            errorBanner = restoreError(error, path: record.path)
        }
        await refreshRestorable()
        await refreshTrashSize()
    }

    func restore(_ result: CleanupItemResult) async {
        guard let receipt = result.receipt, !isCleaning, !isScanning else { return }
        do {
            try receipt.restore()
            lastCleanupResults.removeAll { $0.id == result.id }
            statusMessage = L10n.t("Восстановлено. Обновите результаты.", "Restored. Rescan to update results.", lang: language)
        } catch {
            errorBanner = restoreError(error, path: result.path)
        }
        await refreshRestorable()
        await refreshTrashSize()
    }

    private func restoreError(_ error: Error, path: String) -> String {
        if (error as? POSIXError)?.code == .EEXIST {
            return L10n.t("На прежнем месте уже есть объект с этим именем: \(path)", "Something with this name is already there: \(path)", lang: language)
        }
        return L10n.t("Вернуть не удалось: прежняя папка или объект изменились. Объект остался в Корзине, его можно вернуть в Finder.",
                      "Could not restore: the original folder or the item has changed. The item is still in the Trash, you can put it back in Finder.",
                      lang: language)
    }

    /// Lists the Trash first: the person confirms exactly what disappears.
    func requestEmptyTrash() async {
        guard !isCleaning, !isScanning, pendingTrash == nil else { return }
        let disk = orchestrator.scanner
        let items = await Task.detached(priority: .userInitiated) { TrashBin().contents(scanner: disk) }.value
        guard let items else {
            errorBanner = L10n.t("macOS не показывает Корзину. Дайте CliCla полный доступ к диску.",
                                 "macOS hides the Trash. Give CliCla Full Disk Access.", lang: language)
            return
        }
        guard !items.isEmpty else {
            statusMessage = L10n.t("Корзина пуста.", "The Trash is empty.", lang: language)
            trashSizeBytes = 0
            return
        }
        pendingTrash = items
    }

    func emptyTrash(_ items: [TrashItem]) async {
        guard !isCleaning, !isScanning else { return }
        isCleaning = true
        errorBanner = nil
        let results = await orchestrator.executor.emptyTrash(items)
        lastCleanupResults = results
        let removed = results.filter(\.succeeded).count
        statusMessage = L10n.t("Удалено из Корзины навсегда: \(removed). Осталось: \(results.count - removed).",
                               "Permanently deleted from the Trash: \(removed). Left: \(results.count - removed).", lang: language)
        auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        await refreshRestorable()
        await refreshTrashSize()
        isCleaning = false
    }
}
