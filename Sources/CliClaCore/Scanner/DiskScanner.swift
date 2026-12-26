import Foundation
import Darwin

/// Thread-safe cooperative cancellation token for long-running disk scans.
public final class ScanCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled: Bool = false
    // Scoped to the current GUI operation. Paths never enter ScanReport, SQLite or AI.
    private var samples: [String] = []
    private var failures = 0

    public var diagnostics: [String] { lock.withLock { samples } }
    public var failureCount: Int { lock.withLock { failures } }

    func record(_ path: String, _ operation: String, _ code: Int32) {
        lock.withLock {
            failures += 1
            guard samples.count < 50 else { return }
            let short = (path as NSString).abbreviatingWithTildeInPath
            let reason = code == 0 ? "metadata" : code == EDEADLK ? "iCloud" : String(cString: strerror(code))
            samples.append("\(operation) · \(reason) [\(code)] · \(short)")
        }
    }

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
    /// DeviceFS represents attached devices, not storage available on this Mac.
    public static let deviceFS = NSHomeDirectory() + "/Library/Developer/CoreDevice/DeviceFS"

    public struct Options: Sendable {
        public var minTopLevelBytes: Int64
        public var maxDepthForTopNodes: Int
        public var excludedPrefixes: [String]
        /// Folders deeper than the reported level whose size is needed as well. One pass is enough for both.
        public var alsoMeasure: Set<String> = []
        /// Collect the roots of Git checkouts met on the way.
        public var collectRepositories = false
        /// Collect the user's folders inside this home folder that hold a project file.
        public var collectProjectsInHome: String?

        public init(
            minTopLevelBytes: Int64 = 10 * 1024 * 1024, // 10 MB
            maxDepthForTopNodes: Int = 3,
            excludedPrefixes: [String] = ["/System", "/Volumes", "/dev", "/private/var/vm", DiskScanner.deviceFS]
        ) {
            self.minTopLevelBytes = minTopLevelBytes
            self.maxDepthForTopNodes = maxDepthForTopNodes
            self.excludedPrefixes = excludedPrefixes
        }
    }

    public struct ScanStats: Sendable {
        public let nodes: [ScannedNode]
        /// Results for `Options.alsoMeasure`, by path. A path that was not met has no entry.
        public internal(set) var measured: [String: ScannedNode] = [:]
        public internal(set) var repositories: [String] = []
        public internal(set) var projectFolders: [String] = []
        public let totalFiles: Int
        public let totalDirectories: Int
        public let deduplicatedHardlinks: Int
        public let inaccessibleCount: Int
        public let durationSeconds: Double
    }

    private struct FileIdentity: Hashable {
        let dev: dev_t
        let fileID: UInt64
    }

    // Each reported subtree needs its own hardlink accounting. Merge identities only
    // after publishing a child, so a sibling cannot consume its allocated bytes.
    private final class Measure {
        var bytes: Int64 = 0
        var files = 0
        var dirs = 0
        var errors = 0
        var repository = false
        var privateState = false
        var secrets = false
        var children: [String] = []
        var links: [FileIdentity: Int64] = [:]
        var duplicates = 0
        var newest = Date.distantPast

        private static let secretNames: Set<String> = [
            ".ssh", ".gnupg", ".aws", ".kube", ".env", ".netrc", ".npmrc", ".git-credentials",
            "id_rsa", "id_ed25519", "id_ecdsa", "id_dsa", "credentials", "credentials.json",
            "secrets", "secrets.json", "keychains", "backups.backupdb",
            "mobilesync", "wallet.dat", "login data", "cookies"
        ]
        private static let secretExtensions: Set<Substring> = [
            "secret", "pem", "p12", "pfx", "gpg", "kdbx", "keychain", "keychain-db", "sparsebundle", "photoslibrary"
        ]
        private static let privateNames: Set<String> = ["backup", "backups", "database", "databases", "profiles"]
        private static let privateExtensions: Set<Substring> = [
            "key", "sql", "db", "sqlite", "sqlite3", "sqlite-wal", "sqlite-shm", "db-wal", "db-shm", "realm", "mdb",
            "backup", "bak", "vmdk", "qcow2", "vdi", "pvm", "utm"
        ]
        /// A private key is a few kilobytes of text. A larger `.key` file or a folder is a Keynote presentation.
        private static let largestKeyFile: Int64 = 64 * 1024

        func observe(_ entry: ImmediateEntry) {
            if entry.modTime > newest { newest = entry.modTime }
            guard !entry.isEmptyGitMarker else { return }
            let name = entry.name
            if secrets && (repository || name.utf8.count != 4) { return }
            let lower = name.lowercased()
            if lower == ".git" { repository = true }
            guard !secrets else { return }
            let ext = lower.lastIndex(of: ".").map { lower[lower.index(after: $0)...] }
            if Self.secretNames.contains(lower) || lower.hasPrefix(".env.")
                || ext.map(Self.secretExtensions.contains) == true
                || (ext == "key" && !entry.isDirectory && entry.allocatedBytes <= Self.largestKeyFile) {
                secrets = true
                privateState = true
            } else if !privateState {
                privateState = Self.privateNames.contains(lower) || ext.map(Self.privateExtensions.contains) == true
            }
        }

        func addFile(_ entry: ImmediateEntry, dev: dev_t) {
            files += 1
            if entry.linkCount > 1 {
                let key = FileIdentity(dev: dev, fileID: entry.fileID)
                if links[key] != nil { duplicates += 1; return }
                links[key] = entry.allocatedBytes
            }
            bytes += entry.allocatedBytes
        }

        func merge(_ child: Measure) {
            files += child.files
            dirs += child.dirs
            errors += child.errors
            repository = repository || child.repository
            privateState = privateState || child.privateState
            secrets = secrets || child.secrets
            bytes += child.bytes
            duplicates += child.duplicates
            newest = max(newest, child.newest)
            for (identity, size) in child.links {
                if links[identity] != nil {
                    duplicates += 1
                    bytes -= size
                } else {
                    links[identity] = size
                }
            }
        }

        func node(_ path: String, entry: ImmediateEntry) -> ScannedNode {
            ScannedNode(path: path, name: entry.name, allocatedBytes: bytes, fileCount: files,
                        directoryCount: dirs, isDirectory: entry.isDirectory, lastModified: entry.modTime,
                        topChildrenNames: children, hasHardlinksDeduplicated: duplicates > 0,
                        containsRepository: repository, containsPrivateState: privateState,
                        containsSecrets: secrets,
                        inaccessibleCount: errors, newestChange: newest)
        }
    }

    private final class Results: @unchecked Sendable {
        // Each branch has exactly one writer until concurrentPerform returns.
        let totals = Measure()
        var nodes: [ScannedNode] = []
        var measured: [ScannedNode] = []
        var repositories: [String] = []
        var projectFolders: [String] = []
    }

    private func holdsProjects(_ folder: String, _ options: Options) -> Bool {
        options.collectProjectsInHome.map { ProjectIdentity.isUserFolder(folder, home: $0) } ?? false
    }

    public init() {}

    // Keep the user's spelling for output. Darwin's standard /var and /tmp aliases
    // are expanded explicitly so O_NOFOLLOW_ANY can reject every other symlink.
    private func systemPath(_ path: String) -> String {
        if path == "/var" || path == "/tmp" || path.hasPrefix("/var/") || path.hasPrefix("/tmp/") {
            return "/private" + path
        }
        return path
    }

    private func childPath(_ parent: String, _ name: String) -> String {
        parent == "/" ? "/" + name : parent + "/" + name
    }

    /// Walks up instead of comparing every pair: Space Lens requests thousands of nested roots.
    private func nested(_ path: String, in roots: Set<String>) -> Bool {
        var parent = path
        while parent != "/", !parent.isEmpty {
            parent = (parent as NSString).deletingLastPathComponent
            if roots.contains(parent) { return true }
        }
        return false
    }

    private func excluded(_ path: String, options: Options) -> Bool {
        options.excludedPrefixes.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    public func scanRoots(
        _ roots: [String],
        options: Options = Options(),
        cancellationToken: ScanCancellationToken? = nil
    ) -> ScanStats {
        let start = CFAbsoluteTimeGetCurrent()
        let requested = Set(roots.map { root in
            var path = (root as NSString).expandingTildeInPath
            while path.count > 1 && path.last == "/" { path.removeLast() }
            return path
        })
        let results = Results()
        struct Job: Sendable {
            let path: String
            let entry: ImmediateEntry
            let dev: dev_t
        }
        var jobs: [Job] = []
        for root in requested {
            if cancellationToken?.isCancelled == true { break }
            if excluded(root, options: options) { continue }
            if nested(root, in: requested) { continue }
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: Self.bufferSize, alignment: 8)
            defer { buffer.deallocate() }
            results.totals.errors += enumerate(root, buffer: buffer, token: cancellationToken) { entry, dev in
                let path = childPath(root, entry.name)
                guard !excluded(path, options: options) else { return }
                jobs.append(Job(path: path, entry: entry, dev: dev))
            }
        }

        // A single large Library or workspace must not serialize the entire scan.
        // Partition the first few levels, then merge bottom-up after all writers finish.
        struct Branch: Sendable {
            let job: Job
            let parent: Int?
            let report: Bool
            let wanted: Bool
            let result: Results
        }
        var branches: [Branch] = []
        var leaves: [Int] = []
        let partitionDepth = min(3, max(1, options.maxDepthForTopNodes))
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Self.bufferSize, alignment: 8)
        defer { buffer.deallocate() }
        func partition(_ job: Job, parent: Int?, depth: Int, report: Bool) {
            let index = branches.count
            let result = Results()
            let measure = result.totals
            branches.append(Branch(job: job, parent: parent, report: report,
                                   wanted: options.alsoMeasure.contains(job.path), result: result))
            if options.collectRepositories, job.entry.isDirectory, job.entry.name == ".git" {
                result.repositories.append((job.path as NSString).deletingLastPathComponent)
            }
            measure.observe(job.entry)
            guard job.entry.isDirectory else { measure.addFile(job.entry, dev: job.dev); return }
            if depth >= partitionDepth || index >= 4096 {
                leaves.append(index)
                return
            }
            var subjobs: [Job] = []
            let expose = requested.contains(job.path)
            let mayHoldProject = holdsProjects(job.path, options)
            measure.errors += enumerate(job.path, buffer: buffer, token: cancellationToken) { entry, dev in
                let child = childPath(job.path, entry.name)
                guard !excluded(child, options: options) else { return }
                if measure.children.count < 12 { measure.children.append(entry.name) }
                if mayHoldProject && ProjectIdentity.marks(entry.name) { result.projectFolders.append(job.path) }
                // A small file would never be reported. Do not allocate a branch for each of them.
                if entry.isDirectory || (expose && entry.allocatedBytes >= options.minTopLevelBytes) {
                    subjobs.append(Job(path: child, entry: entry, dev: dev))
                } else {
                    measure.observe(entry)
                    measure.addFile(entry, dev: dev)
                }
            }
            for child in subjobs {
                if cancellationToken?.isCancelled == true { break }
                partition(child, parent: index, depth: depth + 1, report: expose)
            }
        }
        for job in jobs {
            if cancellationToken?.isCancelled == true { break }
            partition(job, parent: nil, depth: 1, report: true)
        }
        let tasks = leaves.map { branches[$0] }
        DispatchQueue.concurrentPerform(iterations: tasks.count) { i in
            if cancellationToken?.isCancelled == true { return }
            let branch = tasks[i]
            walk(branch.job.path, into: branch.result, requested: requested, options: options,
                 token: cancellationToken)
        }
        for branch in branches.reversed() {
            if cancellationToken?.isCancelled == true { break }
            let measure = branch.result.totals
            let job = branch.job
            results.nodes.append(contentsOf: branch.result.nodes)
            results.measured.append(contentsOf: branch.result.measured)
            results.repositories.append(contentsOf: branch.result.repositories)
            results.projectFolders.append(contentsOf: branch.result.projectFolders)
            if branch.wanted { results.measured.append(measure.node(job.path, entry: job.entry)) }
            if branch.report && (measure.bytes >= options.minTopLevelBytes || measure.files == 0 || measure.errors > 0) {
                results.nodes.append(measure.node(job.path, entry: job.entry))
            }
            if job.entry.isDirectory { measure.dirs += 1 }
            let parent = branch.parent.map { branches[$0].result } ?? results
            parent.totals.merge(measure)
            measure.links.removeAll()
        }
        let totals = results.totals
        let sorted = results.nodes.sorted {
            $0.allocatedBytes == $1.allocatedBytes ? $0.path < $1.path : $0.allocatedBytes > $1.allocatedBytes
        }
        var stats = ScanStats(nodes: sorted, totalFiles: totals.files, totalDirectories: totals.dirs,
                              deduplicatedHardlinks: totals.duplicates, inaccessibleCount: totals.errors,
                              durationSeconds: CFAbsoluteTimeGetCurrent() - start)
        stats.measured = Dictionary(results.measured.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        stats.repositories = Set(results.repositories).sorted()
        stats.projectFolders = Set(results.projectFolders).sorted()
        return stats
    }

    public func measurePath(_ path: String) -> ScannedNode? {
        measurePath(path, token: nil)
    }

    func measurePath(_ path: String, token: ScanCancellationToken?) -> ScannedNode? {
        guard token?.isCancelled != true else { return nil }
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded != Self.deviceFS, !expanded.hasPrefix(Self.deviceFS + "/") else { return nil }
        let fd = open(systemPath(expanded), O_EVTONLY | O_NOFOLLOW_ANY)
        guard fd >= 0 else {
            let code = errno
            if code != ENOENT && code != ENOTDIR { token?.record(expanded, "open", code) }
            return nil
        }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { token?.record(expanded, "fstat", errno); return nil }
        let kind = st.st_mode & S_IFMT
        guard kind == S_IFDIR || kind == S_IFREG else { return nil }
        let entry = ImmediateEntry(name: (expanded as NSString).lastPathComponent,
                                   isDirectory: kind == S_IFDIR, allocatedBytes: Int64(st.st_blocks) * 512,
                                   fileID: st.st_ino, linkCount: UInt32(st.st_nlink),
                                   modTime: Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)),
                                   isEmptyGitMarker: false)
        let result = Results()
        let measure = result.totals
        measure.observe(entry)
        if entry.isDirectory {
            walk(expanded, into: result, requested: [], options: Options(excludedPrefixes: [Self.deviceFS]), token: token)
        } else {
            measure.addFile(entry, dev: st.st_dev)
        }
        guard token?.isCancelled != true else { return nil }
        return measure.node(expanded, entry: entry)
    }

    private struct ImmediateEntry: Sendable {
        let name: String
        let isDirectory: Bool
        let allocatedBytes: Int64
        let fileID: UInt64
        let linkCount: UInt32
        let modTime: Date
        /// uv leaves an empty `.git` file so that Git ignores its cache. A checkout or a worktree is never empty.
        let isEmptyGitMarker: Bool
    }

    private enum Work {
        case visit(String, Measure, Bool)
        case finish(String, ImmediateEntry, Measure, Measure, reported: Bool, wanted: Bool)
    }

    // Only children of requested roots need separate accumulators. All deeper
    // descendants contribute directly to the nearest reported ancestor.
    private func walk(_ path: String, into result: Results, requested: Set<String>, options: Options,
                      token: ScanCancellationToken?) {
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Self.bufferSize, alignment: 8)
        defer { buffer.deallocate() }
        var stack: [Work] = [.visit(path, result.totals, true)]
        while let work = stack.popLast() {
            if token?.isCancelled == true { return }
            switch work {
            case let .finish(child, entry, sub, parent, reported, wanted):
                if reported && (sub.bytes >= options.minTopLevelBytes || sub.files == 0 || sub.errors > 0) {
                    result.nodes.append(sub.node(child, entry: entry))
                }
                if wanted { result.measured.append(sub.node(child, entry: entry)) }
                parent.merge(sub)
            case let .visit(dir, parent, collectNames):
                let report = requested.contains(dir)
                let mayHoldProject = holdsProjects(dir, options)
                let checkFileExclusions = options.excludedPrefixes.contains { $0.hasPrefix(dir + "/") }
                let errors = enumerate(dir, buffer: buffer, token: token) { entry, dev in
                    let child = entry.isDirectory || report || checkFileExclusions ? childPath(dir, entry.name) : ""
                    if !child.isEmpty && excluded(child, options: options) { return }
                    if collectNames && parent.children.count < 12 { parent.children.append(entry.name) }
                    if mayHoldProject && ProjectIdentity.marks(entry.name) { result.projectFolders.append(dir) }
                    let wanted = entry.isDirectory && options.alsoMeasure.contains(child)
                    let sub = report || wanted ? Measure() : parent
                    sub.observe(entry)
                    if entry.isDirectory {
                        if options.collectRepositories && entry.name == ".git" { result.repositories.append(dir) }
                        if sub !== parent {
                            stack.append(.finish(child, entry, sub, parent, reported: report, wanted: wanted))
                        }
                        parent.dirs += 1
                        stack.append(.visit(child, sub, sub !== parent))
                    } else {
                        sub.addFile(entry, dev: dev)
                        if report {
                            if sub.bytes >= options.minTopLevelBytes {
                                result.nodes.append(sub.node(child, entry: entry))
                            }
                            parent.merge(sub)
                        }
                    }
                }
                parent.errors += errors
            }
        }
    }

    /// The length decides, not the blocks: a compressed or offloaded file takes no blocks either.
    static func isEmptyFile(_ name: String, in folder: Int32) -> Bool {
        var st = stat()
        return fstatat(folder, name, &st, AT_SYMLINK_NOFOLLOW) == 0 && st.st_mode & S_IFMT == S_IFREG && st.st_size == 0
    }

    private static let bufferSize = 64 * 1024
    private func enumerate(_ dirPath: String, buffer rawBuffer: UnsafeMutableRawPointer,
                           token: ScanCancellationToken?, visit: (ImmediateEntry, dev_t) -> Void) -> Int {
        let fd = open(systemPath(dirPath), O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
        guard fd >= 0 else { token?.record(dirPath, "open", errno); return 1 }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { token?.record(dirPath, "fstat", errno); return 1 }
        var errors = 0
        var attrList = attrlist()
        attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrList.commonattr =
            UInt32(ATTR_CMN_RETURNED_ATTRS) |
            UInt32(ATTR_CMN_NAME) |
            UInt32(ATTR_CMN_OBJTYPE) |
            UInt32(ATTR_CMN_MODTIME) |
            UInt32(ATTR_CMN_FILEID)
        attrList.fileattr = UInt32(ATTR_FILE_LINKCOUNT) | UInt32(ATTR_FILE_ALLOCSIZE)

        while token?.isCancelled != true {
            let count = getattrlistbulk(fd, &attrList, rawBuffer, Self.bufferSize, 0)
            if count < 0 { token?.record(dirPath, "getattrlistbulk", errno); return errors + 1 }
            if count == 0 { break }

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

                if name.isEmpty || objType == 0 {
                    token?.record(dirPath, "name/type", 0)
                    errors += 1
                } else if objType == UInt32(VDIR.rawValue) || objType == UInt32(VREG.rawValue) {
                    let isDir = objType == UInt32(VDIR.rawValue)
                    if !isDir && (returned.fileattr & attrList.fileattr != attrList.fileattr || fileID == 0) {
                        token?.record(childPath(dirPath, name), "fileID/attributes", 0)
                        errors += 1
                    }
                    let marker = !isDir && allocSize == 0 && name.utf8.count == 4 && name.lowercased() == ".git"
                        && Self.isEmptyFile(name, in: fd)
                    visit(ImmediateEntry(name: name, isDirectory: isDir, allocatedBytes: allocSize,
                                         fileID: fileID, linkCount: linkCount, modTime: modTime,
                                         isEmptyGitMarker: marker), st.st_dev)
                }
                cursor = cursor.advanced(by: Int(entryLength))
            }
        }
        return errors
    }
}
