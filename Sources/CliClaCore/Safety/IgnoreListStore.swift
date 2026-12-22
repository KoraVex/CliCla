import Foundation
import Darwin

/// Persists user-ignored paths in `~/Library/Application Support/CliCla/ignore.json`
/// so both the GUI and `clicla` CLI respect the same ignore list.
public final class IgnoreListStore: Sendable {
    public let filePath: String

    public init(filePath: String = "\(NSHomeDirectory())/Library/Application Support/CliCla/ignore.json") {
        self.filePath = filePath
    }

    // Missing is a fresh profile. Invalid data must never become permission to clean.
    public func validatedPaths() -> [String]? {
        var st = stat()
        guard lstat(filePath, &st) == 0 else { return errno == ENOENT ? [] : nil }
        guard st.st_mode & S_IFMT == S_IFREG, st.st_size <= 4_194_304 else { return nil }
        let fd = open(filePath, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var actual = stat()
        guard fstat(fd, &actual) == 0, actual.st_dev == st.st_dev,
              actual.st_ino == st.st_ino, actual.st_size == st.st_size,
              let data = try? file.read(upToCount: 4_194_305), data.count == st.st_size,
              let paths = try? JSONDecoder().decode([String].self, from: data),
              paths.allSatisfy(Self.valid) else { return nil }
        return Array(Set(paths)).sorted()
    }

    private static func valid(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.utf8.contains(0) &&
            !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
    }

    public func loadPaths() -> [String] {
        validatedPaths() ?? ["/"]
    }

    public func savePaths(_ paths: [String]) {
        guard validatedPaths() != nil, paths.allSatisfy(Self.valid) else { return }
        let unique = Array(Set(paths.map { ($0 as NSString).standardizingPath })).sorted()
        let dir = (filePath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(unique), data.count <= 4_194_304 {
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
        return loadPaths()
    }

    public func isIgnored(_ path: String, ignoredPaths: [String]? = nil) -> Bool {
        let list = ignoredPaths ?? loadPaths()
        let normalized = (path as NSString).standardizingPath
        let folded = normalized.lowercased()
        return list.contains { entry in
            let ignored = (entry as NSString).standardizingPath.lowercased()
            return folded == ignored || folded.hasPrefix(ignored + "/")
                || ignored.hasPrefix(folded + "/") || ignored == "/"
        }
    }
}
