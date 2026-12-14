import Foundation

/// Persists user-ignored paths in `~/Library/Application Support/CliCla/ignore.json`
/// so both the GUI and `clicla` CLI respect the same ignore list.
public final class IgnoreListStore: Sendable {
    public let filePath: String

    public init(filePath: String = "\(NSHomeDirectory())/Library/Application Support/CliCla/ignore.json") {
        self.filePath = filePath
    }

    public func loadPaths() -> [String] {
        guard let data = FileManager.default.contents(atPath: filePath),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return Array(Set(decoded)).sorted()
    }

    public func savePaths(_ paths: [String]) {
        let unique = Array(Set(paths.map { ($0 as NSString).standardizingPath })).sorted()
        let dir = (filePath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(unique) {
            try? data.write(to: URL(fileURLWithPath: filePath), options: .atomic)
        }
    }

    public func add(path: String) -> [String] {
        var current = loadPaths()
        let normalized = (path as NSString).standardizingPath
        if !current.contains(normalized) {
            current.append(normalized)
            savePaths(current)
        }
        return loadPaths()
    }

    public func remove(path: String) -> [String] {
        let normalized = (path as NSString).standardizingPath
        let updated = loadPaths().filter { $0 != normalized }
        savePaths(updated)
        return updated
    }

    public func isIgnored(_ path: String, ignoredPaths: [String]? = nil) -> Bool {
        let list = ignoredPaths ?? loadPaths()
        let normalized = (path as NSString).standardizingPath
        return list.contains { ignored in
            normalized == ignored || normalized.hasPrefix(ignored + "/")
        }
    }
}
