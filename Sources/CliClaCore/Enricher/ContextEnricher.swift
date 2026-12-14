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
            let normalized = prefix.hasSuffix("/") ? prefix : prefix + "/"
            var names = Set<String>()
            for entry in openPaths {
                if entry.path == prefix || entry.path.hasPrefix(normalized) {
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
        let bytesReturned = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        let pidCount = Int(bytesReturned) / MemoryLayout<pid_t>.size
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

            let fdBufSize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            if fdBufSize <= 0 { continue }

            let fdCount = Int(fdBufSize) / fdInfoSize
            var fdInfos = [proc_fdinfo](repeating: proc_fdinfo(), count: fdCount)
            let actualBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fdInfos, fdBufSize)
            let actualCount = Int(actualBytes) / fdInfoSize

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
                    arguments: ["-C", node.path, "status", "--porcelain"],
                    timeoutSeconds: 3
                )
                if statusRes.exitCode == 0 && !statusRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    isDirty = true
                }
                let unpushedRes = ShellRunner.run(
                    executable: "/usr/bin/git",
                    arguments: ["-C", node.path, "rev-list", "--count", "@{u}..HEAD"],
                    timeoutSeconds: 3
                )
                if unpushedRes.exitCode == 0,
                   let count = Int(unpushedRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)),
                   count > 0 {
                    hasUnpushed = true
                }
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
