import Foundation
import Darwin

/// One thing lying in the Trash, exactly as it was when the person was asked.
public struct TrashItem: Sendable, Identifiable {
    public var id: String { path }
    public let path: String
    public let bytes: Int64
    let identity: FileIdentity
}

/// The Trash of the startup disk. Deletion here is permanent, so only the items shown before are removed.
public struct TrashBin: Sendable {
    let directory: String

    public init(directory: String = NSHomeDirectory() + "/.Trash") { self.directory = directory }

    /// nil when macOS does not let the app read the Trash (no Full Disk Access).
    public func contents(scanner: DiskScanner = DiskScanner()) -> [TrashItem]? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return nil }
        return names.filter { $0 != ".DS_Store" }.sorted().compactMap { name in
            let path = directory + "/" + name
            guard let identity = FileIdentity(path: path) else { return nil }
            return TrashItem(path: path, bytes: scanner.measurePath(path)?.allocatedBytes ?? 0, identity: identity)
        }
    }

    /// The reason to leave an item in the Trash, or nil. The whole tree is checked before anything is removed.
    func refusal(_ item: TrashItem, open: ContextEnricher.OpenFilesSnapshot) -> String? {
        guard (item.path as NSString).deletingLastPathComponent == directory,
              FileIdentity(path: item.path) == item.identity else { return "Путь изменился." }
        // A link is removed by itself, its target is never touched.
        let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: item.path)) != nil
        if !isLink {
            let check = SafetyGuard().isPathSafeToMutate(item.path)
            if !check.safe { return check.reason }
        }
        if !open.processesUsing(prefix: item.path).isEmpty {
            return "Закройте приложения, использующие объект, и повторите проверку."
        }
        guard DirectUnlink.check(item.path, expected: item.identity).0 else {
            return "Осталось в Корзине: внутри есть репозиторий Git или файлы без доступа. Удалите в Finder."
        }
        return nil
    }
}

extension ActionExecutor {
    /// Removes the listed items for good. Everything else in the Trash stays.
    public func emptyTrash(_ items: [TrashItem], bin: TrashBin = TrashBin()) async -> [CleanupItemResult] {
        await emptyTrash(items, bin: bin, open: ContextEnricher().snapshotOpenFiles())
    }

    func emptyTrash(_ items: [TrashItem], bin: TrashBin, open: ContextEnricher.OpenFilesSnapshot) async -> [CleanupItemResult] {
        var results: [CleanupItemResult] = []
        for item in items {
            let outcome: (Bool, String)
            if open.openPaths.isEmpty {
                outcome = (false, "Не удалось проверить открытые файлы.")
            } else if let reason = bin.refusal(item, open: open) {
                outcome = (false, reason)
            } else {
                let (ok, error) = DirectUnlink.remove(item.path, expected: item.identity)
                outcome = (ok, error ?? "Удалено из Корзины навсегда.")
            }
            let result = CleanupItemResult(findingId: item.id, path: item.path, action: .directUnlink, dryRun: false,
                                           succeeded: outcome.0, estimatedBytes: outcome.0 ? item.bytes : 0, message: outcome.1)
            results.append(result)
            await auditLogger.record(AuditEntry(dryRun: false, path: item.path, actionDescription: ActionKind.directUnlink.displayName,
                risk: .review, source: .userChoice, estimatedBytes: result.estimatedBytes, succeeded: outcome.0, message: outcome.1))
        }
        return results
    }
}
