import Foundation
import Darwin
import CryptoKit

public struct DuplicateFileItem: Identifiable, Codable, Sendable, Hashable {
    public var id: String { path }
    public let scannedIdentity: FileIdentity?
    public let path: String
    public let name: String
    public let sizeBytes: Int64
    public let lastModified: Date
    public let isSuggestedKeep: Bool
    public let isServiceCopy: Bool
    public let isReadOnly: Bool

    public init(
        path: String,
        name: String,
        sizeBytes: Int64,
        lastModified: Date,
        isSuggestedKeep: Bool,
        isServiceCopy: Bool = false,
        isReadOnly: Bool = false
    ) {
        self.scannedIdentity = FileIdentity(path: path)
        self.path = path
        self.name = name
        self.sizeBytes = sizeBytes
        self.lastModified = lastModified
        self.isSuggestedKeep = isSuggestedKeep
        self.isServiceCopy = isServiceCopy
        self.isReadOnly = isReadOnly || isServiceCopy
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

    /// Copies that can go to the Trash while the suggested one stays.
    public var extraCopies: [DuplicateFileItem] {
        let own = files.filter { !$0.isReadOnly }
        // The suggested file may be gone after a manual choice. One copy stays all the same.
        guard let keep = own.first(where: \.isSuggestedKeep) ?? own.first else { return [] }
        return own.filter { $0.path != keep.path }
    }

    public init(sha256Hex: String, fileSizeBytes: Int64, files: [DuplicateFileItem]) {
        self.sha256Hex = sha256Hex
        self.fileSizeBytes = fileSizeBytes
        self.files = files
    }
}

/// Fast 3-stage local byte-for-byte duplicate finder:
/// 1. Group regular files by exact logical size (`st_size`) via `lstat`.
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
        collect(roots: roots, minBytes: minBytes, maxDepth: maxDepth, maxGroups: maxGroups, extended: false)
    }

    /// Whole home folder. A matching file inside a package cannot safely replace a personal copy,
    /// so only groups with several personal copies can be cleaned.
    public func scanExtended(home: String = NSHomeDirectory()) -> [DuplicateGroup] {
        collect(roots: [home], minBytes: 1024 * 1024, maxDepth: .max, maxGroups: .max, extended: true)
    }

    private func collect(roots: [String], minBytes: Int64, maxDepth: Int, maxGroups: Int,
                         extended: Bool) -> [DuplicateGroup] {
        struct RawEntry: Sendable {
            let path: String
            let name: String
            let size: Int64
            let modDate: Date
            let service: Bool
        }

        let expandedRoots = roots
            .map { ($0 as NSString).expandingTildeInPath }
            .filter { FileManager.default.fileExists(atPath: $0) }

        // Stage 1: Collect candidates & bucket by exact file size
        var sizeBuckets: [Int64: [RawEntry]] = [:]
        var seenInodes: [dev_t: Set<ino_t>] = [:]

        for root in expandedRoots {
            var rootStat = stat()
            guard lstat(root, &rootStat) == 0, rootStat.st_mode & S_IFMT == S_IFDIR else { continue }
            var stack = [(root, 0, false)]
            while let (dirPath, depth, service) = stack.popLast() {
                guard let entries = autoreleasepool(invoking: { try? FileManager.default.contentsOfDirectory(atPath: dirPath) }) else { continue }
                let repository = entries.contains(".git")
                for name in entries {
                    let fullPath = dirPath + "/" + name
                    var st = stat()
                    guard lstat(fullPath, &st) == 0, st.st_dev == rootStat.st_dev, st.st_flags & UInt32(SF_DATALESS) == 0 else { continue }
                    let mode = st.st_mode & S_IFMT
                    if mode == S_IFDIR {
                        guard !ModelStore.holdsBlobs(fullPath) else { continue }
                        let excluded = shouldSkip(name: name)
                        if depth < maxDepth && (extended || !excluded) {
                            let personalRoot = !extended || depth == 0 && Self.defaultRoots.contains("~/" + name)
                            let managed = service || excluded || name.hasPrefix(".") ||
                                (depth == 0 && !personalRoot) || repository
                            stack.append((fullPath, depth + 1, managed))
                        }
                    } else if mode == S_IFREG {
                        let size = Int64(st.st_size)
                        guard size >= minBytes, st.st_blocks > 0 else { continue }
                        // Skip hardlinks to the exact same inode (they don't free space independently)
                        if !seenInodes[st.st_dev, default: []].insert(st.st_ino).inserted {
                            continue
                        }
                        let mod = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                        sizeBuckets[size, default: []].append(
                            RawEntry(path: fullPath, name: name, size: size, modDate: mod, service: service || repository || name.hasPrefix(".") || (extended && depth == 0))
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
                    if let fHash = Self.fullSHA256(path: entry.path, expectedSize: entry.size) {
                        fullMap[fHash, default: []].append(entry)
                    }
                }

                for (hashHex, dupes) in fullMap where dupes.count > 1 {
                    let sorted = dupes.sorted {
                        if $0.modDate != $1.modDate { return $0.modDate < $1.modDate }
                        if $0.path.count != $1.path.count { return $0.path.count < $1.path.count }
                        return $0.path < $1.path
                    }
                    // App and repository files are never removed here and never count as the copy that stays.
                    let personal = sorted.filter { !$0.service }
                    let keep = personal.count > 1 ? personal[0].path : nil
                    let items = sorted.map { e in
                        DuplicateFileItem(
                            path: e.path,
                            name: e.name,
                            sizeBytes: e.size,
                            lastModified: e.modDate,
                            isSuggestedKeep: e.path == keep,
                            isServiceCopy: e.service,
                            isReadOnly: keep == nil
                        )
                    }
                    collected.append(DuplicateGroup(sha256Hex: hashHex, fileSizeBytes: sorted[0].size, files: items))
                }
            }
        }

        return Array(collected.items.sorted { $0.reclaimableBytes > $1.reclaimableBytes }.prefix(max(0, maxGroups)))
    }

    public func buildRemovalFinding(for item: DuplicateFileItem) -> Finding {
        Finding(
            path: item.path,
            displayName: item.name,
            category: "Дубликаты файлов",
            estimatedBytes: item.sizeBytes,
            risk: item.isReadOnly ? .personal : .review,
            source: .deterministicRule,
            explanation: "Точный побайтовый дубликат (SHA-256 подтверждён).",
            consequence: "Копия будет перенесена в Корзину (можно восстановить).",
            action: .moveToTrash,
            isSelected: false
        ).matchingSnapshot(item.scannedIdentity)
    }

    private func shouldSkip(name: String) -> Bool {
        if Self.skippedDirectories.contains(name) { return true }
        let ext = (name as NSString).pathExtension.lowercased()
        return !ext.isEmpty && Self.skippedPackageExtensions.contains(ext)
    }

    private static func partialSHA256(path: String, fileSize: Int64) -> String? {
        digest(path: path, size: fileSize, sample: true)
    }

    /// Recheck both the selected files and an independent retained copy before a batch.
    public func canRemove(_ items: [DuplicateFileItem], from groups: [DuplicateGroup]) -> Bool {
        let paths = Set(items.map(\.path))
        guard !items.isEmpty, !items.contains(where: { $0.isReadOnly }), paths.count == items.count else { return false }
        var checked = Set<String>()
        for group in groups {
            let selected = group.files.filter { paths.contains($0.path) }
            guard !selected.isEmpty else { continue }
            func unchanged(_ file: DuplicateFileItem) -> Bool {
                Self.fullSHA256(path: file.path, expectedSize: group.fileSizeBytes) == group.sha256Hex
            }
            guard group.files.contains(where: { !$0.isReadOnly && !paths.contains($0.path) && unchanged($0) }),
                  selected.allSatisfy(unchanged) else { return false }
            checked.formUnion(selected.map(\.path))
        }
        return checked == paths
    }

    private static func fullSHA256(path: String, expectedSize: Int64) -> String? {
        digest(path: path, size: expectedSize, sample: false)
    }

    /// Keep a single buffer per worker even when hashing large archives on a GCD queue.
    private static func digest(path: String, size: Int64, sample: Bool) -> String? {
        let local = path.hasPrefix("/tmp/") || path.hasPrefix("/var/") ? "/private" + path : path
        let fd = open(local, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var initial = stat()
        guard fstat(fd, &initial) == 0, initial.st_mode & S_IFMT == S_IFREG,
              initial.st_flags & UInt32(SF_DATALESS) == 0, initial.st_size == size else { return nil }

        let capacity = sample ? 4096 : 256 * 1024
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: capacity, alignment: 16)
        defer { buffer.deallocate() }
        var hash = SHA256()
        func consume(_ start: Int64, _ end: Int64) -> Bool {
            var offset = start
            while offset < end {
                let count = pread(fd, buffer.baseAddress, min(capacity, Int(end - offset)), offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                hash.update(bufferPointer: UnsafeRawBufferPointer(start: buffer.baseAddress, count: count))
                offset += Int64(count)
            }
            return true
        }
        if sample && size > 8192 {
            guard consume(0, 4096), consume(size - 4096, size) else { return nil }
        } else if !consume(0, size) { return nil }
        var final = stat()
        guard fstat(fd, &final) == 0, FileIdentity(initial) == FileIdentity(final),
              FileIdentity(path: path) == FileIdentity(initial) else { return nil }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
