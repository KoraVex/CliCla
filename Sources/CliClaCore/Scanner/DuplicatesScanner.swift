import Foundation
import Darwin
import CryptoKit

public struct DuplicateFileItem: Identifiable, Codable, Sendable, Hashable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let sizeBytes: Int64
    public let lastModified: Date
    public let isSuggestedKeep: Bool

    public init(
        path: String,
        name: String,
        sizeBytes: Int64,
        lastModified: Date,
        isSuggestedKeep: Bool
    ) {
        self.path = path
        self.name = name
        self.sizeBytes = sizeBytes
        self.lastModified = lastModified
        self.isSuggestedKeep = isSuggestedKeep
    }
}

public struct DuplicateGroup: Identifiable, Codable, Sendable, Hashable {
    public var id: String { sha256Hex }
    public let sha256Hex: String
    public let fileSizeBytes: Int64
    public let files: [DuplicateFileItem]

    public var reclaimableBytes: Int64 {
        guard files.count > 1 else { return 0 }
        return fileSizeBytes * Int64(files.count - 1)
    }

    public init(sha256Hex: String, fileSizeBytes: Int64, files: [DuplicateFileItem]) {
        self.sha256Hex = sha256Hex
        self.fileSizeBytes = fileSizeBytes
        self.files = files
    }
}

/// Fast 3-stage local byte-for-byte duplicate finder:
/// 1. Group regular files by exact logical size (`st_size`) via `getattrlistbulk` (`O_NOFOLLOW`).
/// 2. Compute 4 KB head+tail partial SHA-256 only for size-colliding buckets.
/// 3. Compute full streaming SHA-256 only for partial-hash collisions.
/// Suggests keeping the oldest (and shortest-path) copy. 100% local, never sent to AI.
public final class DuplicatesScanner: Sendable {
    public static let defaultRoots: [String] = [
        "~/Downloads",
        "~/Desktop",
        "~/Documents",
        "~/Movies",
        "~/Music",
        "~/Pictures"
    ]

    private static let skippedDirectories: Set<String> = [
        ".git", "node_modules", ".venv", "venv", ".build", "DerivedData", "Pods"
    ]

    private static let skippedPackageExtensions: Set<String> = [
        "photoslibrary", "musiclibrary", "tvlibrary", "photolibrary",
        "app", "framework", "bundle", "xcodeproj", "xcworkspace"
    ]

    public init() {}

    public func scan(
        roots: [String] = DuplicatesScanner.defaultRoots,
        minBytes: Int64 = 1024 * 1024, // 1 MB default
        maxDepth: Int = 8,
        maxGroups: Int = 150
    ) -> [DuplicateGroup] {
        struct RawEntry: Sendable {
            let path: String
            let name: String
            let size: Int64
            let modDate: Date
            let fileID: UInt64
        }

        let expandedRoots = roots
            .map { ($0 as NSString).expandingTildeInPath }
            .filter { FileManager.default.fileExists(atPath: $0) }

        // Stage 1: Collect candidates & bucket by exact file size
        var sizeBuckets: [Int64: [RawEntry]] = [:]
        var seenInodes = Set<UInt64>()

        for root in expandedRoots {
            var stack: [(String, Int)] = [(root, 0)]
            while let (dirPath, depth) = stack.popLast() {
                guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dirPath) else { continue }
                for name in entries {
                    let fullPath = (dirPath as NSString).appendingPathComponent(name)
                    var st = stat()
                    guard lstat(fullPath, &st) == 0 else { continue }
                    let mode = st.st_mode & S_IFMT
                    if mode == S_IFDIR {
                        if depth < maxDepth && !shouldSkip(name: name) {
                            stack.append((fullPath, depth + 1))
                        }
                    } else if mode == S_IFREG {
                        let size = Int64(st.st_size)
                        guard size >= minBytes else { continue }
                        // Skip hardlinks to the exact same inode (they don't free space independently)
                        if st.st_nlink > 1 && !seenInodes.insert(st.st_ino).inserted {
                            continue
                        }
                        let mod = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                        sizeBuckets[size, default: []].append(
                            RawEntry(path: fullPath, name: name, size: size, modDate: mod, fileID: st.st_ino)
                        )
                    }
                }
            }
        }

        let candidateBuckets = sizeBuckets.values.filter { $0.count > 1 }
        guard !candidateBuckets.isEmpty else { return [] }

        final class LockedGroups: @unchecked Sendable {
            private let lock = NSLock()
            var items: [DuplicateGroup] = []
            func append(_ g: DuplicateGroup) {
                lock.lock()
                items.append(g)
                lock.unlock()
            }
        }
        let collected = LockedGroups()

        // Stage 2 & 3: Partial hash -> Full streaming SHA-256 in parallel per size bucket
        DispatchQueue.concurrentPerform(iterations: candidateBuckets.count) { idx in
            let bucket = candidateBuckets[idx]
            var partialMap: [String: [RawEntry]] = [:]
            for entry in bucket {
                if let pHash = Self.partialSHA256(path: entry.path, fileSize: entry.size) {
                    partialMap[pHash, default: []].append(entry)
                }
            }

            for partialGroup in partialMap.values where partialGroup.count > 1 {
                var fullMap: [String: [RawEntry]] = [:]
                for entry in partialGroup {
                    if let fHash = Self.fullSHA256(path: entry.path) {
                        fullMap[fHash, default: []].append(entry)
                    }
                }

                for (hashHex, dupes) in fullMap where dupes.count > 1 {
                    let sorted = dupes.sorted {
                        if $0.modDate != $1.modDate { return $0.modDate < $1.modDate }
                        if $0.path.count != $1.path.count { return $0.path.count < $1.path.count }
                        return $0.path < $1.path
                    }
                    let items = sorted.enumerated().map { index, e in
                        DuplicateFileItem(
                            path: e.path,
                            name: e.name,
                            sizeBytes: e.size,
                            lastModified: e.modDate,
                            isSuggestedKeep: index == 0
                        )
                    }
                    collected.append(DuplicateGroup(sha256Hex: hashHex, fileSizeBytes: sorted[0].size, files: items))
                }
            }
        }

        return Array(collected.items.sorted { $0.reclaimableBytes > $1.reclaimableBytes }.prefix(maxGroups))
    }

    public func buildRemovalFinding(for item: DuplicateFileItem) -> Finding {
        Finding(
            path: item.path,
            displayName: item.name,
            category: "Дубликаты файлов",
            estimatedBytes: item.sizeBytes,
            risk: .review,
            source: .deterministicRule,
            explanation: "Точный побайтовый дубликат (SHA-256 подтверждён).",
            consequence: "Копия будет перенесена в Корзину (можно восстановить).",
            action: .moveToTrash,
            isSelected: false
        )
    }

    private func shouldSkip(name: String) -> Bool {
        if Self.skippedDirectories.contains(name) { return true }
        let ext = (name as NSString).pathExtension.lowercased()
        return !ext.isEmpty && Self.skippedPackageExtensions.contains(ext)
    }

    private static func partialSHA256(path: String, fileSize: Int64) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        let chunk = 4096
        var hasher = SHA256()
        if let head = try? fh.read(upToCount: chunk) {
            hasher.update(data: head)
        }
        if fileSize > Int64(chunk * 2) {
            do {
                try fh.seek(toOffset: UInt64(fileSize - Int64(chunk)))
                if let tail = try fh.read(upToCount: chunk) {
                    hasher.update(data: tail)
                }
            } catch {
                return nil
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func fullSHA256(path: String) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        while true {
            guard let data = try? fh.read(upToCount: 256 * 1024), !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
