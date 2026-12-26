import Foundation
import Darwin

/// Enriches scanned nodes with live runtime context:
/// 1. Open file descriptors held by the current user's running processes (`proc_pidinfo`).
/// 2. Git repository dirty / unpushed commit status.
/// 3. Empty directory checks.
public final class ContextEnricher: Sendable {
    public init() {}

    /// Snapshot of currently open file paths mapped to process names (current user UID only).
    public struct OpenFilesSnapshot: Sendable {
        public let openPaths: [(path: String, processName: String)]

        public func processesUsing(prefix: String) -> [String] {
            // libproc reports canonical paths, including /private/var and /private/tmp.
            var canonical = prefix
            if let resolved = realpath(prefix, nil) {
                canonical = String(cString: resolved)
                free(resolved)
            }
            let normalized = canonical.hasSuffix("/") ? canonical : canonical + "/"
            var names = Set<String>()
            for entry in openPaths {
                if entry.path == canonical || entry.path.hasPrefix(normalized) {
                    names.insert(entry.processName)
                }
            }
            return Array(names).sorted()
        }
    }

    /// Collects open vnode paths for all processes owned by `getuid()` using Darwin `libproc`.
    public func snapshotOpenFiles() -> OpenFilesSnapshot {
        let myUID = getuid()
        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return OpenFilesSnapshot(openPaths: []) }

        var pids = [pid_t](repeating: 0, count: Int(estimatedCount) * 2)
        let returnedCount = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        // proc_listallpids returns a PID count, unlike PROC_PIDLISTFDS below.
        let pidCount = min(Int(returnedCount), pids.count)
        guard pidCount > 0 else { return OpenFilesSnapshot(openPaths: []) }

        var results: [(String, String)] = []
        let fdInfoSize = MemoryLayout<proc_fdinfo>.size

        for i in 0..<pidCount {
            let pid = pids[i]
            if pid <= 0 { continue }

            var bsdInfo = proc_bsdinfo()
            let bsdLen = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, Int32(MemoryLayout<proc_bsdinfo>.size))
            if bsdLen <= 0 || bsdInfo.pbi_uid != myUID { continue }

            let procName = withUnsafePointer(to: bsdInfo.pbi_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) * 2) {
                    String(cString: $0)
                }
            }

            // A shell standing in a project, or a program started from it, holds no file descriptor there.
            // Our own working folder says nothing about the user's work.
            if pid != getpid() {
                var folders = proc_vnodepathinfo()
                if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &folders, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 {
                    let folder = withUnsafePointer(to: folders.pvi_cdir.vip_path) { ptr in
                        ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
                    }
                    if folder.count > 1 && !folder.hasPrefix("/System/") { results.append((folder, procName)) }
                }
                var program = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
                if proc_pidpath(pid, &program, UInt32(program.count)) > 0,
                   let path = program.withUnsafeBufferPointer({ String(validatingCString: $0.baseAddress!) }),
                   !path.hasPrefix("/System/") { results.append((path, procName)) }
            }

            let fdBufSize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            if fdBufSize <= 0 { continue }

            let fdCount = Int(fdBufSize) / fdInfoSize
            var fdInfos = [proc_fdinfo](repeating: proc_fdinfo(), count: fdCount)
            let actualBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fdInfos, fdBufSize)
            guard actualBytes > 0 else { continue }
            let actualCount = min(Int(actualBytes) / fdInfoSize, fdCount)

            for j in 0..<actualCount {
                let fdInfo = fdInfos[j]
                guard fdInfo.proc_fdtype == PROX_FDTYPE_VNODE else { continue }
                var vnodeInfo = vnode_fdinfowithpath()
                let vnodeLen = proc_pidfdinfo(
                    pid,
                    fdInfo.proc_fd,
                    PROC_PIDFDVNODEPATHINFO,
                    &vnodeInfo,
                    Int32(MemoryLayout<vnode_fdinfowithpath>.size)
                )
                if vnodeLen > 0 {
                    let path = withUnsafePointer(to: vnodeInfo.pvip.vip_path) { ptr in
                        ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                            String(cString: $0)
                        }
                    }
                    if !path.isEmpty && !path.hasPrefix("/dev/") && !path.hasPrefix("/System/") {
                        results.append((path, procName))
                    }
                }
            }
        }

        return OpenFilesSnapshot(openPaths: results)
    }

    public func enrich(node: ScannedNode, openFiles: OpenFilesSnapshot) -> EnrichmentContext {
        let processes = openFiles.processesUsing(prefix: node.path)
        let isEmpty = node.isDirectory && node.fileCount == 0

        var hasGit = false
        var isDirty = false
        var hasUnpushed = false

        if node.isDirectory {
            let gitDir = (node.path as NSString).appendingPathComponent(".git")
            if FileManager.default.fileExists(atPath: gitDir) {
                hasGit = true
                let statusRes = ShellRunner.run(
                    executable: "/usr/bin/git",
                    arguments: ["--no-optional-locks", "-C", node.path, "status", "--porcelain"],
                    timeoutSeconds: 3
                )
                if statusRes.exitCode != 0 || !statusRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    isDirty = true
                }
                let unpushedRes = ShellRunner.run(
                    executable: "/usr/bin/git",
                    arguments: ["-C", node.path, "rev-list", "--count", "--branches", "HEAD", "--not", "--remotes"],
                    timeoutSeconds: 3
                )
                let count = Int(unpushedRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
                hasUnpushed = unpushedRes.exitCode != 0 || count != 0
            }
        }

        let extensions = Array(Set(
            node.topChildrenNames
                .map { ($0 as NSString).pathExtension.lowercased() }
                .filter { !$0.isEmpty && $0.count <= 8 }
        )).sorted().prefix(5)

        return EnrichmentContext(
            openByProcesses: processes,
            hasGitRepo: hasGit,
            isGitDirty: isDirty,
            hasUnpushedCommits: hasUnpushed,
            isEmptyDirectory: isEmpty,
            topExtensions: Array(extensions)
        )
    }
}

/// Remembers for a moment that a checkout is clean and published, so a batch of files from one project
/// does not repeat the same two slow questions for every file. What concerns the file itself is always asked again.
final class RepositoryMemo {
    static let lifetime: Duration = .seconds(2)
    /// Anything Git could not answer counts as unsaved.
    enum State { case published, unpublished, unsaved }
    private var known: [String: (at: ContinuousClock.Instant, state: State)] = [:]

    func state(_ root: String, ask: () -> State) -> State {
        if let last = known[root], last.at.duration(to: .now) < Self.lifetime { return last.state }
        let answer = ask()
        known[root] = (.now, answer)
        return answer
    }
}

extension ContextEnricher {
    /// An artifact can be inside a nested package or a worktree (.git is a file).
    /// Only ignored outputs of a clean, published checkout may be reviewed.
    /// `isOldBuild` is asked only when unpublished commits are the single objection: an ignored build folder
    /// holds none of them, so an abandoned one may go. Unsaved edits close the path in any case.
    static func protectedByRepository(_ path: String, memo: RepositoryMemo = RepositoryMemo(),
                                      isOldBuild: () -> Bool = { false }) -> Bool {
        var parent = (path as NSString).deletingLastPathComponent
        while !parent.isEmpty && parent != "/" {
            var info = stat()
            if lstat(parent + "/.git", &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFDIR || info.st_mode & S_IFMT == S_IFREG else { return true }
                let base = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-C", parent]
                func git(_ args: [String]) -> ShellOutput {
                    ShellRunner.run(executable: "/usr/bin/git", arguments: base + args, timeoutSeconds: 3)
                }
                let relative = String(path.dropFirst(parent.count + 1))
                guard git(["check-ignore", "-q", "--", relative]).exitCode == 0 else { return true }
                let tracked = git(["ls-files", "--", relative])
                guard tracked.exitCode == 0, tracked.stdout.isEmpty else { return true }
                let state = memo.state(parent) {
                    let status = git(["status", "--porcelain"])
                    guard status.exitCode == 0, status.stdout.isEmpty else { return .unsaved }
                    let unpublished = git(["rev-list", "--count", "--branches", "HEAD", "--not", "--remotes"])
                    guard unpublished.exitCode == 0,
                          let count = Int(unpublished.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) else { return .unsaved }
                    return count == 0 ? .published : .unpublished
                }
                switch state {
                case .published: return false
                case .unpublished: return !isOldBuild()
                case .unsaved: return true
                }
            }
            if errno != ENOENT { return true }
            parent = (parent as NSString).deletingLastPathComponent
        }
        return false
    }
}
