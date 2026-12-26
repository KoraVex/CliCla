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
    /// Space this file gives back. Smaller than its size when APFS shares the blocks with a copy elsewhere.
    public let diskBytes: Int64
    /// Files of one group with the same number share all their blocks, so space returns only with the last of them.
    public let cloneSet: Int?

    public init(
        path: String,
        name: String,
        sizeBytes: Int64,
        lastModified: Date,
        isSuggestedKeep: Bool,
        isServiceCopy: Bool = false,
        isReadOnly: Bool = false,
        diskBytes: Int64? = nil,
        cloneSet: Int? = nil
    ) {
        self.scannedIdentity = FileIdentity(path: path)
        self.path = path
        self.name = name
        self.sizeBytes = sizeBytes
        self.lastModified = lastModified
        self.isSuggestedKeep = isSuggestedKeep
        self.isServiceCopy = isServiceCopy
        self.isReadOnly = isReadOnly || isServiceCopy
        self.diskBytes = min(sizeBytes, diskBytes ?? sizeBytes)
        self.cloneSet = cloneSet
    }
}

public struct DuplicateGroup: Identifiable, Codable, Sendable, Hashable {
    public var id: String { sha256Hex }
    public let sha256Hex: String
    public let fileSizeBytes: Int64
    public let files: [DuplicateFileItem]

    public var reclaimableBytes: Int64 { freedBytes(removing: Set(extraCopies.map(\.path))) }

    /// Space that really returns after these files are gone.
    public func freedBytes(removing paths: Set<String>) -> Int64 {
        // A set of clones returns its blocks only when none of its files is left.
        let alive = Set(files.lazy.filter { !paths.contains($0.path) }.compactMap(\.cloneSet))
        var counted = Set<Int>()
        return files.reduce(0) { sum, file in
            guard paths.contains(file.path) else { return sum }
            guard let set = file.cloneSet else { return sum + file.diskBytes }
            return alive.contains(set) || !counted.insert(set).inserted ? sum : sum + file.diskBytes
        }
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
        maxDepth: Int = .max,
        maxGroups: Int = .max,
        token: ScanCancellationToken? = nil
    ) -> [DuplicateGroup] {
        collect(roots: roots, minBytes: minBytes, maxDepth: maxDepth, maxGroups: maxGroups, extended: false, token: token)
    }

    /// Whole home folder. A matching file inside a package cannot safely replace a personal copy,
    /// so only groups with several personal copies can be cleaned.
    public func scanExtended(home: String = NSHomeDirectory(), token: ScanCancellationToken? = nil) -> [DuplicateGroup] {
        collect(roots: [home], minBytes: 1024 * 1024, maxDepth: .max, maxGroups: .max, extended: true, token: token)
    }

    private func collect(roots: [String], minBytes: Int64, maxDepth: Int, maxGroups: Int,
                         extended: Bool, token: ScanCancellationToken?) -> [DuplicateGroup] {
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
                if token?.isCancelled == true { return [] }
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
                if token?.isCancelled == true { return }
                if let pHash = Self.partialSHA256(path: entry.path, fileSize: entry.size) {
                    partialMap[pHash, default: []].append(entry)
                }
            }

            for partialGroup in partialMap.values where partialGroup.count > 1 {
                var fullMap: [String: [RawEntry]] = [:]
                for entry in partialGroup {
                    if let fHash = Self.fullSHA256(path: entry.path, expectedSize: entry.size, token: token) {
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
                    let disk = Self.diskUse(sorted.map(\.path))
                    let items = zip(sorted, disk).map { e, disk in
                        DuplicateFileItem(
                            path: e.path,
                            name: e.name,
                            sizeBytes: e.size,
                            lastModified: e.modDate,
                            isSuggestedKeep: e.path == keep,
                            isServiceCopy: e.service,
                            isReadOnly: keep == nil,
                            diskBytes: disk.bytes,
                            cloneSet: disk.set
                        )
                    }
                    collected.append(DuplicateGroup(sha256Hex: hashHex, fileSizeBytes: sorted[0].size, files: items))
                }
            }
        }

        if token?.isCancelled == true { return [] }
        return Array(collected.items.sorted { $0.reclaimableBytes > $1.reclaimableBytes }.prefix(max(0, maxGroups)))
    }

    /// Files that occupy the very same blocks get one number.
    private static func diskUse(_ paths: [String]) -> [(bytes: Int64?, set: Int?)] {
        let analyzer = APFSExtentAnalyzer()
        let extents = paths.map { analyzer.physicalExtents(forFileAt: $0) }
        return paths.indices.map { index in
            let same = extents[index].isEmpty ? [] : extents.indices.filter { extents[$0] == extents[index] }
            // A clone counts its size once for the whole set, any other file only the blocks nobody else uses.
            return same.count > 1 ? (nil, same[0]) : (APFSExtentAnalyzer.privateBytes(paths[index]), nil)
        }
    }

    /// The estimates add up to what the whole batch frees.
    public func buildRemovalFindings(for items: [DuplicateFileItem], in groups: [DuplicateGroup]) -> [Finding] {
        var home = [String: Int]()
        for (index, group) in groups.enumerated() { for file in group.files { home[file.path] = index } }
        var removed = [Int: Set<String>]()
        return items.map { item in
            guard let index = home[item.path] else { return buildRemovalFinding(for: item) }
            let before = groups[index].freedBytes(removing: removed[index] ?? [])
            removed[index, default: []].insert(item.path)
            return buildRemovalFinding(for: item, freed: groups[index].freedBytes(removing: removed[index] ?? []) - before)
        }
    }

    public func buildRemovalFinding(for item: DuplicateFileItem, freed: Int64? = nil) -> Finding {
        Finding(
            path: item.path,
            displayName: item.name,
            category: "Дубликаты файлов",
            estimatedBytes: freed ?? item.diskBytes,
            risk: item.isReadOnly ? .personal : .review,
            source: .userChoice,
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

    /// All or nothing: every chosen file must pass `removable`.
    public func canRemove(_ items: [DuplicateFileItem], from groups: [DuplicateGroup]) -> Bool {
        !items.isEmpty && Set(items.map(\.path)).count == items.count && removable(items, from: groups).count == items.count
    }

    /// Reads the chosen files and one copy that stays, and returns the files that are still true duplicates.
    /// A changed file is left out alone. A group whose remaining copies all changed is left out whole.
    /// `progress` gets the bytes read so far and the bytes to read.
    public func removable(_ items: [DuplicateFileItem], from groups: [DuplicateGroup], token: ScanCancellationToken? = nil,
                          progress: (@Sendable (Int64, Int64) -> Void)? = nil) -> [DuplicateFileItem] {
        let paths = Set(items.map(\.path))
        let work = groups.compactMap { group -> (group: DuplicateGroup, chosen: [DuplicateFileItem], stay: [DuplicateFileItem])? in
            let chosen = group.files.filter { !$0.isReadOnly && paths.contains($0.path) }
            let stay = group.files.filter { !$0.isReadOnly && !paths.contains($0.path) }
            return chosen.isEmpty || stay.isEmpty ? nil : (group, chosen, stay)
        }
        let total = work.reduce(Int64(0)) { $0 + $1.group.fileSizeBytes * Int64($1.chosen.count + 1) }

        final class State: @unchecked Sendable {
            private let lock = NSLock()
            private var read: Int64 = 0
            private(set) var good = Set<String>()
            func add(_ bytes: Int64) -> Int64 { lock.withLock { read += bytes; return read } }
            func keep(_ path: String) { lock.withLock { _ = good.insert(path) } }
        }
        let state = State()
        DispatchQueue.concurrentPerform(iterations: work.count) { index in
            let (group, chosen, stay) = work[index]
            func unchanged(_ file: DuplicateFileItem) -> Bool {
                if token?.isCancelled == true { return false }
                return Self.fullSHA256(path: file.path, expectedSize: group.fileSizeBytes, token: token) == group.sha256Hex
            }
            let survives = stay.contains(where: unchanged)
            progress?(state.add(group.fileSizeBytes), total)
            for file in chosen {
                if survives, unchanged(file) { state.keep(file.path) }
                progress?(state.add(group.fileSizeBytes), total)
            }
        }
        guard token?.isCancelled != true else { return [] }
        return items.filter { state.good.contains($0.path) }
    }

    private static func fullSHA256(path: String, expectedSize: Int64, token: ScanCancellationToken? = nil) -> String? {
        digest(path: path, size: expectedSize, sample: false, token: token)
    }

    /// Keep a single buffer per worker even when hashing large archives on a GCD queue.
    private static func digest(path: String, size: Int64, sample: Bool, token: ScanCancellationToken? = nil) -> String? {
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
                if token?.isCancelled == true { return false }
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
