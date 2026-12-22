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
    /// Largest contents known from the same pass. Empty for files, packages and the deepest level.
    public let children: [SpaceLensEntry]

    public init(
        path: String,
        name: String,
        allocatedBytes: Int64,
        fileCount: Int,
        isDirectory: Bool,
        shareOfParent: Double,
        children: [SpaceLensEntry] = []
    ) {
        self.scannedIdentity = FileIdentity(path: path)
        self.path = path
        self.name = name
        self.allocatedBytes = allocatedBytes
        self.fileCount = fileCount
        self.isDirectory = isDirectory
        self.shareOfParent = shareOfParent
        self.children = children
    }
}

/// Interactive drill-down Space Lens scanner: measures immediate children of any directory
/// concurrently via `DiskScanner` (`getattrlistbulk` + hardlink dedup) and computes relative shares.
public final class SpaceLensScanner: Sendable {
    public init() {}

    /// One pass measures the folder and two levels below it, so the map can show nesting
    /// and entering a tile needs no wait.
    public func inspectDirectory(
        path: String,
        scanner: DiskScanner = DiskScanner(),
        minBytes: Int64 = 1024 * 1024,
        levels: Int = 2,
        cancellationToken: ScanCancellationToken? = nil
    ) -> [SpaceLensEntry] {
        let root = (path as NSString).expandingTildeInPath
        var roots = [root]
        var frontier = [root]
        for _ in 0..<max(0, levels) {
            var next = [String]()
            for parent in frontier where cancellationToken?.isCancelled != true && roots.count + next.count < Self.maxRoots {
                next += Self.folders(in: parent)
            }
            next = Array(next.prefix(Self.maxRoots - roots.count))
            roots += next
            frontier = next
        }
        var options = DiskScanner.Options(minTopLevelBytes: minBytes)
        options.excludedPrefixes = Self.exclusions(options.excludedPrefixes, opening: root)
        let stats = scanner.scanRoots(roots, options: options, cancellationToken: cancellationToken)
        guard cancellationToken?.isCancelled != true else { return [] }
        let byParent = Dictionary(grouping: stats.nodes) { ($0.path as NSString).deletingLastPathComponent }

        func build(_ parent: String, depth: Int) -> [SpaceLensEntry] {
            var nodes = byParent[parent] ?? []
            if depth > 0 { nodes.removeAll { $0.allocatedBytes < minBytes } }
            let total = max(Int64(1), nodes.reduce(Int64(0)) { $0 + $1.allocatedBytes })
            return nodes.map { node in
                SpaceLensEntry(
                    path: node.path, name: node.name, allocatedBytes: node.allocatedBytes,
                    fileCount: node.fileCount, isDirectory: node.isDirectory,
                    shareOfParent: Double(node.allocatedBytes) / Double(total),
                    children: node.isDirectory && depth < levels ? build(node.path, depth: depth + 1) : []
                )
            }
        }
        return build(root, depth: 0)
    }

    /// A folder on an external disk was opened on purpose. Skipping it would report an empty folder.
    static func exclusions(_ prefixes: [String], opening root: String) -> [String] {
        root.hasPrefix("/Volumes/") ? prefixes.filter { $0 != "/Volumes" } : prefixes
    }

    private static let maxRoots = 4000
    /// Contents of a package are not user folders. Show it as one object.
    private static let packages: Set<String> = ["app", "photoslibrary", "framework", "bundle", "xcarchive", "musiclibrary", "tvlibrary", "pvm", "utmvm"]

    private static func folders(in parent: String) -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: parent) else { return [] }
        return names.compactMap { name in
            guard !packages.contains((name as NSString).pathExtension.lowercased()) else { return nil }
            let path = parent == "/" ? "/" + name : parent + "/" + name
            var st = stat()
            return lstat(path, &st) == 0 && st.st_mode & S_IFMT == S_IFDIR ? path : nil
        }
    }

    public func buildRemovalFinding(for entry: SpaceLensEntry) -> Finding {
        Finding(
            path: entry.path,
            displayName: entry.name,
            category: "Space Lens",
            estimatedBytes: entry.allocatedBytes,
            risk: .review,
            source: .userChoice,
            explanation: "Выбрано вручную в Space Lens (\(entry.isDirectory ? "папка" : "файл")).",
            consequence: "Будет перенесено в Корзину (можно восстановить).",
            action: .moveToTrash,
            isSelected: false
        ).matchingSnapshot(entry.scannedIdentity)
    }
}
