import Foundation

public struct SpaceLensEntry: Identifiable, Sendable, Hashable {
    public var id: String { path }
    public let scannedIdentity: FileIdentity?
    public let path: String
    public let name: String
    public let allocatedBytes: Int64
    public let fileCount: Int
    public let isDirectory: Bool
    public let shareOfParent: Double

    public init(
        path: String,
        name: String,
        allocatedBytes: Int64,
        fileCount: Int,
        isDirectory: Bool,
        shareOfParent: Double
    ) {
        self.scannedIdentity = FileIdentity(path: path)
        self.path = path
        self.name = name
        self.allocatedBytes = allocatedBytes
        self.fileCount = fileCount
        self.isDirectory = isDirectory
        self.shareOfParent = shareOfParent
    }
}

/// Interactive drill-down Space Lens scanner: measures immediate children of any directory
/// concurrently via `DiskScanner` (`getattrlistbulk` + hardlink dedup) and computes relative shares.
public final class SpaceLensScanner: Sendable {
    public init() {}

    public func inspectDirectory(
        path: String,
        scanner: DiskScanner = DiskScanner(),
        minBytes: Int64 = 1024 * 1024
    ) -> [SpaceLensEntry] {
        let expanded = (path as NSString).expandingTildeInPath
        let options = DiskScanner.Options(minTopLevelBytes: minBytes)
        let stats = scanner.scanRoots([expanded], options: options)
        let total = max(Int64(1), stats.nodes.reduce(Int64(0)) { $0 + $1.allocatedBytes })
        return stats.nodes.map { node in
            SpaceLensEntry(
                path: node.path,
                name: node.name,
                allocatedBytes: node.allocatedBytes,
                fileCount: node.fileCount,
                isDirectory: node.isDirectory,
                shareOfParent: Double(node.allocatedBytes) / Double(total)
            )
        }
    }

    public func buildRemovalFinding(for entry: SpaceLensEntry) -> Finding {
        Finding(
            path: entry.path,
            displayName: entry.name,
            category: "Space Lens",
            estimatedBytes: entry.allocatedBytes,
            risk: .review,
            source: .deterministicRule,
            explanation: "Выбрано вручную в Space Lens (\(entry.isDirectory ? "папка" : "файл")).",
            consequence: "Будет перенесено в Корзину (можно восстановить).",
            action: .moveToTrash,
            isSelected: false
        ).matchingSnapshot(entry.scannedIdentity)
    }
}
