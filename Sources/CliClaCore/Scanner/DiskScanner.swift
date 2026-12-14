import Foundation
import Darwin

/// Thread-safe cooperative cancellation token for long-running disk scans.
public final class ScanCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled: Bool = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

/// Fast, non-following macOS filesystem scanner powered by POSIX `getattrlistbulk`.
/// Deduplicates hardlinks by (st_dev, ATTR_CMN_FILEID) and uses ATTR_FILE_ALLOCSIZE
/// so sparse files reflect physical disk allocation rather than logical length.
public final class DiskScanner: Sendable {
    public struct Options: Sendable {
        public var minTopLevelBytes: Int64
        public var maxDepthForTopNodes: Int
        public var excludedPrefixes: [String]

        public init(
            minTopLevelBytes: Int64 = 10 * 1024 * 1024, // 10 MB
            maxDepthForTopNodes: Int = 3,
            excludedPrefixes: [String] = ["/System", "/Volumes", "/dev", "/private/var/vm"]
        ) {
            self.minTopLevelBytes = minTopLevelBytes
            self.maxDepthForTopNodes = maxDepthForTopNodes
            self.excludedPrefixes = excludedPrefixes
        }
    }

    public struct ScanStats: Sendable {
        public let nodes: [ScannedNode]
        public let totalFiles: Int
        public let totalDirectories: Int
        public let deduplicatedHardlinks: Int
        public let durationSeconds: Double
    }

    private struct FileIdentity: Hashable {
        let dev: dev_t
        let fileID: UInt64
    }

    private final class MutableScanState: @unchecked Sendable {
        private let lock = NSLock()
        private var seenHardlinks = Set<FileIdentity>()
        var deduplicatedCount: Int = 0
        var totalFiles: Int = 0
        var totalDirectories: Int = 0

        func tryInsertHardlink(_ identity: FileIdentity) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            let inserted = seenHardlinks.insert(identity).inserted
            if !inserted {
                deduplicatedCount += 1
            }
            return inserted
        }

        func addCounts(files: Int, dirs: Int) {
            lock.lock()
            totalFiles += files
            totalDirectories += dirs
            lock.unlock()
        }
    }

    public init() {}

    /// Scans a list of target roots (e.g. `~`, `~/Library`, `~/Library/Caches`, `~/Library/Application Support`)
    /// concurrently across top-level entries, accurately deduplicating hardlinks.
    public func scanRoots(
        _ roots: [String],
        options: Options = Options(),
        cancellationToken: ScanCancellationToken? = nil
    ) -> ScanStats {
        let start = CFAbsoluteTimeGetCurrent()
        let state = MutableScanState()

        struct ScanTask: Sendable {
            let fullPath: String
            let entry: ImmediateEntry
        }

        var tasks: [ScanTask] = []
        var seenTaskPaths = Set<String>()
        for root in roots {
            let expanded = (root as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: expanded) else { continue }
            let children = listImmediateEntries(at: expanded)
            for entry in children {
                let fullPath = (expanded as NSString).appendingPathComponent(entry.name)
                if options.excludedPrefixes.contains(where: { fullPath.hasPrefix($0) }) {
                    continue
                }
                if seenTaskPaths.insert(fullPath).inserted {
                    tasks.append(ScanTask(fullPath: fullPath, entry: entry))
                }
            }
        }

        let immutableTasks = tasks
        final class LockedNodes: @unchecked Sendable {
            private let lock = NSLock()
            var items: [ScannedNode] = []
            init(capacity: Int) { items.reserveCapacity(capacity) }
            func append(_ node: ScannedNode) {
                lock.lock()
                items.append(node)
                lock.unlock()
            }
        }
        let collected = LockedNodes(capacity: immutableTasks.count)

        DispatchQueue.concurrentPerform(iterations: immutableTasks.count) { idx in
            if cancellationToken?.isCancelled == true { return }
            let task = immutableTasks[idx]
            let entry = task.entry
            let fullPath = task.fullPath
            if entry.isDirectory {
                let measured = measureDirectory(path: fullPath, state: state, cancellationToken: cancellationToken)
                state.addCounts(files: measured.fileCount, dirs: measured.dirCount)
                if measured.allocatedBytes >= options.minTopLevelBytes || measured.fileCount == 0 {
                    let node = ScannedNode(
                        path: fullPath,
                        name: entry.name,
                        allocatedBytes: measured.allocatedBytes,
                        fileCount: measured.fileCount,
                        directoryCount: measured.dirCount,
                        isDirectory: true,
                        lastModified: entry.modTime,
                        topChildrenNames: measured.topChildren,
                        hasHardlinksDeduplicated: measured.hardlinksDeduped
                    )
                    collected.append(node)
                }
            } else if entry.allocatedBytes >= options.minTopLevelBytes {
                state.addCounts(files: 1, dirs: 0)
                let node = ScannedNode(
                    path: fullPath,
                    name: entry.name,
                    allocatedBytes: entry.allocatedBytes,
                    fileCount: 1,
                    directoryCount: 0,
                    isDirectory: false,
                    lastModified: entry.modTime,
                    topChildrenNames: [],
                    hasHardlinksDeduplicated: false
                )
                collected.append(node)
            }
        }

        var results = collected.items
        results.sort { $0.allocatedBytes > $1.allocatedBytes }
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        return ScanStats(
            nodes: results,
            totalFiles: state.totalFiles,
            totalDirectories: state.totalDirectories,
            deduplicatedHardlinks: state.deduplicatedCount,
            durationSeconds: elapsed
        )
    }

    /// Measures exact allocated size of a single path (directory or file) using `getattrlistbulk`.
    public func measurePath(_ path: String) -> ScannedNode? {
        let expanded = (path as NSString).expandingTildeInPath
        var st = stat()
        guard lstat(expanded, &st) == 0 else { return nil }
        let isDir = (st.st_mode & S_IFMT) == S_IFDIR
        let name = (expanded as NSString).lastPathComponent
        let modDate = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))

        if !isDir {
            let allocBytes = Int64(st.st_blocks) * 512
            return ScannedNode(
                path: expanded,
                name: name,
                allocatedBytes: allocBytes,
                fileCount: 1,
                directoryCount: 0,
                isDirectory: false,
                lastModified: modDate
            )
        }

        let state = MutableScanState()
        let m = measureDirectory(path: expanded, state: state)
        return ScannedNode(
            path: expanded,
            name: name,
            allocatedBytes: m.allocatedBytes,
            fileCount: m.fileCount,
            directoryCount: m.dirCount,
            isDirectory: true,
            lastModified: modDate,
            topChildrenNames: m.topChildren,
            hasHardlinksDeduplicated: m.hardlinksDeduped
        )
    }

    private struct ImmediateEntry: Sendable {
        let name: String
        let isDirectory: Bool
        let isSymlink: Bool
        let allocatedBytes: Int64
        let fileID: UInt64
        let linkCount: UInt32
        let modTime: Date
    }

    private struct DirectoryMeasure {
        var allocatedBytes: Int64 = 0
        var fileCount: Int = 0
        var dirCount: Int = 0
        var topChildren: [String] = []
        var hardlinksDeduped: Bool = false
    }

    private func measureDirectory(
        path: String,
        state: MutableScanState,
        cancellationToken: ScanCancellationToken? = nil
    ) -> DirectoryMeasure {
        var measure = DirectoryMeasure()
        var rootStat = stat()
        guard lstat(path, &rootStat) == 0 else { return measure }
        let rootDev = rootStat.st_dev

        var stack: [(String, Int)] = [(path, 0)]
        let bufferSize = 64 * 1024
        let rawBuffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
        defer { rawBuffer.deallocate() }

        var attrList = attrlist()
        attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrList.commonattr =
            UInt32(ATTR_CMN_RETURNED_ATTRS) |
            UInt32(ATTR_CMN_NAME) |
            UInt32(ATTR_CMN_OBJTYPE) |
            UInt32(ATTR_CMN_MODTIME) |
            UInt32(ATTR_CMN_FILEID)
        attrList.fileattr =
            UInt32(ATTR_FILE_LINKCOUNT) |
            UInt32(ATTR_FILE_ALLOCSIZE)

        while let (currentDir, depth) = stack.popLast() {
            if cancellationToken?.isCancelled == true { break }
            let fd = open(currentDir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            if fd < 0 { continue }
            defer { close(fd) }

            while true {
                let count = getattrlistbulk(fd, &attrList, rawBuffer, bufferSize, 0)
                if count <= 0 { break }

                var cursor = rawBuffer
                for _ in 0..<Int(count) {
                    let entryLength = cursor.loadUnaligned(as: UInt32.self)
                    var field = cursor.advanced(by: MemoryLayout<UInt32>.size)

                    let returned = field.loadUnaligned(as: attribute_set_t.self)
                    field = field.advanced(by: MemoryLayout<attribute_set_t>.size)

                    var name = ""
                    if (returned.commonattr & UInt32(ATTR_CMN_NAME)) != 0 {
                        let ref = field.loadUnaligned(as: attrreference_t.self)
                        let namePtr = field.advanced(by: Int(ref.attr_dataoffset))
                            .assumingMemoryBound(to: CChar.self)
                        name = String(cString: namePtr)
                        field = field.advanced(by: MemoryLayout<attrreference_t>.size)
                    }

                    var objType: UInt32 = 0
                    if (returned.commonattr & UInt32(ATTR_CMN_OBJTYPE)) != 0 {
                        objType = field.loadUnaligned(as: UInt32.self)
                        field = field.advanced(by: MemoryLayout<UInt32>.size)
                    }

                    if (returned.commonattr & UInt32(ATTR_CMN_MODTIME)) != 0 {
                        field = field.advanced(by: MemoryLayout<timespec>.size)
                    }

                    var fileID: UInt64 = 0
                    if (returned.commonattr & UInt32(ATTR_CMN_FILEID)) != 0 {
                        fileID = field.loadUnaligned(as: UInt64.self)
                        field = field.advanced(by: MemoryLayout<UInt64>.size)
                    }

                    var linkCount: UInt32 = 1
                    if (returned.fileattr & UInt32(ATTR_FILE_LINKCOUNT)) != 0 {
                        linkCount = field.loadUnaligned(as: UInt32.self)
                        field = field.advanced(by: MemoryLayout<UInt32>.size)
                    }

                    var allocSize: Int64 = 0
                    if (returned.fileattr & UInt32(ATTR_FILE_ALLOCSIZE)) != 0 {
                        allocSize = field.loadUnaligned(as: Int64.self)
                    }

                    if depth == 0 && measure.topChildren.count < 12 && !name.isEmpty {
                        measure.topChildren.append(name)
                    }

                    if objType == UInt32(VDIR.rawValue) {
                        measure.dirCount += 1
                        if !name.isEmpty {
                            let childPath = (currentDir as NSString).appendingPathComponent(name)
                            stack.append((childPath, depth + 1))
                        }
                    } else if objType == UInt32(VREG.rawValue) {
                        measure.fileCount += 1
                        if linkCount > 1 && fileID != 0 {
                            let identity = FileIdentity(dev: rootDev, fileID: fileID)
                            if state.tryInsertHardlink(identity) {
                                measure.allocatedBytes += allocSize
                            } else {
                                measure.hardlinksDeduped = true
                            }
                        } else {
                            measure.allocatedBytes += allocSize
                        }
                    }
                    // Symlinks (VLNK) are intentionally NOT followed.

                    cursor = cursor.advanced(by: Int(entryLength))
                }
            }
        }

        return measure
    }

    private func listImmediateEntries(at dirPath: String) -> [ImmediateEntry] {
        let fd = open(dirPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        let bufferSize = 64 * 1024
        let rawBuffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
        defer { rawBuffer.deallocate() }

        var attrList = attrlist()
        attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrList.commonattr =
            UInt32(ATTR_CMN_RETURNED_ATTRS) |
            UInt32(ATTR_CMN_NAME) |
            UInt32(ATTR_CMN_OBJTYPE) |
            UInt32(ATTR_CMN_MODTIME) |
            UInt32(ATTR_CMN_FILEID)
        attrList.fileattr = UInt32(ATTR_FILE_LINKCOUNT) | UInt32(ATTR_FILE_ALLOCSIZE)

        var entries: [ImmediateEntry] = []

        while true {
            let count = getattrlistbulk(fd, &attrList, rawBuffer, bufferSize, 0)
            if count <= 0 { break }

            var cursor = rawBuffer
            for _ in 0..<Int(count) {
                let entryLength = cursor.loadUnaligned(as: UInt32.self)
                var field = cursor.advanced(by: MemoryLayout<UInt32>.size)

                let returned = field.loadUnaligned(as: attribute_set_t.self)
                field = field.advanced(by: MemoryLayout<attribute_set_t>.size)

                var name = ""
                if (returned.commonattr & UInt32(ATTR_CMN_NAME)) != 0 {
                    let ref = field.loadUnaligned(as: attrreference_t.self)
                    let namePtr = field.advanced(by: Int(ref.attr_dataoffset))
                        .assumingMemoryBound(to: CChar.self)
                    name = String(cString: namePtr)
                    field = field.advanced(by: MemoryLayout<attrreference_t>.size)
                }

                var objType: UInt32 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_OBJTYPE)) != 0 {
                    objType = field.loadUnaligned(as: UInt32.self)
                    field = field.advanced(by: MemoryLayout<UInt32>.size)
                }

                var modTime = Date.distantPast
                if (returned.commonattr & UInt32(ATTR_CMN_MODTIME)) != 0 {
                    let ts = field.loadUnaligned(as: timespec.self)
                    modTime = Date(timeIntervalSince1970: TimeInterval(ts.tv_sec))
                    field = field.advanced(by: MemoryLayout<timespec>.size)
                }

                var fileID: UInt64 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_FILEID)) != 0 {
                    fileID = field.loadUnaligned(as: UInt64.self)
                    field = field.advanced(by: MemoryLayout<UInt64>.size)
                }

                var linkCount: UInt32 = 1
                if (returned.fileattr & UInt32(ATTR_FILE_LINKCOUNT)) != 0 {
                    linkCount = field.loadUnaligned(as: UInt32.self)
                    field = field.advanced(by: MemoryLayout<UInt32>.size)
                }

                var allocSize: Int64 = 0
                if (returned.fileattr & UInt32(ATTR_FILE_ALLOCSIZE)) != 0 {
                    allocSize = field.loadUnaligned(as: Int64.self)
                }

                if !name.isEmpty {
                    entries.append(
                        ImmediateEntry(
                            name: name,
                            isDirectory: objType == UInt32(VDIR.rawValue),
                            isSymlink: objType == UInt32(VLNK.rawValue),
                            allocatedBytes: allocSize,
                            fileID: fileID,
                            linkCount: linkCount,
                            modTime: modTime
                        )
                    )
                }

                cursor = cursor.advanced(by: Int(entryLength))
            }
        }

        return entries
    }
}
