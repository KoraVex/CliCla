import Foundation
import Darwin

/// Typed, safe cleanup executor with Dry-Run, Shell Script export, and Audit Logging.
/// Replaces naive `rm -rf` with:
/// - `MoveToTrash` (native macOS Trash with Put Back)
/// - `DirectUnlink` (`O_NOFOLLOW` safe traversal + `chflags nouchg` + `chmod u+w`)
/// - `NativeCommandAdapter` (`brew`, `xcrun simctl`, `tmutil`, `docker`, `brctl`)
/// - `LaunchdAdapter` (`launchctl bootout` + Trash plist)
public final class ActionExecutor: Sendable {
    private let safetyGuard: SafetyGuard
    private let auditLogger: AuditLogger

    public init(
        safetyGuard: SafetyGuard = SafetyGuard(),
        auditLogger: AuditLogger = AuditLogger()
    ) {
        self.safetyGuard = safetyGuard
        self.auditLogger = auditLogger
    }

    public func execute(findings: [Finding], dryRun: Bool) async -> [CleanupItemResult] {
        var results: [CleanupItemResult] = []

        for rawFinding in findings {
            // Re-enforce SafetyGuard right before execution (TOCTOU defense)
            let finding = safetyGuard.enforce(on: rawFinding)
            if finding.isBlockedBySafety {
                let msg = finding.warnings.last ?? "Заблокировано SafetyGuard."
                let res = CleanupItemResult(
                    findingId: finding.id,
                    path: finding.path,
                    action: finding.action,
                    dryRun: dryRun,
                    succeeded: false,
                    estimatedBytes: 0,
                    message: msg
                )
                results.append(res)
                await log(finding: finding, result: res)
                continue
            }

            if dryRun {
                let res = CleanupItemResult(
                    findingId: finding.id,
                    path: finding.path,
                    action: finding.action,
                    dryRun: true,
                    succeeded: true,
                    estimatedBytes: finding.estimatedBytes,
                    message: "[DRY-RUN] \(finding.action.displayName) → \(finding.path)"
                )
                results.append(res)
                await log(finding: finding, result: res)
                continue
            }

            let res = performAction(for: finding)
            results.append(res)
            await log(finding: finding, result: res)
        }

        return results
    }

    private func performAction(for finding: Finding) -> CleanupItemResult {
        switch finding.action {
        case .moveToTrash:
            let url = URL(fileURLWithPath: finding.path)
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                return CleanupItemResult(
                    findingId: finding.id,
                    path: finding.path,
                    action: finding.action,
                    dryRun: false,
                    succeeded: true,
                    estimatedBytes: finding.estimatedBytes,
                    message: "Перемещено в Корзину."
                )
            } catch {
                return CleanupItemResult(
                    findingId: finding.id,
                    path: finding.path,
                    action: finding.action,
                    dryRun: false,
                    succeeded: false,
                    estimatedBytes: 0,
                    message: "Ошибка переноса в Корзину: \(error.localizedDescription)"
                )
            }

        case .directUnlink:
            let (ok, errMsg) = safeRecursiveUnlink(path: finding.path)
            return CleanupItemResult(
                findingId: finding.id,
                path: finding.path,
                action: finding.action,
                dryRun: false,
                succeeded: ok,
                estimatedBytes: ok ? finding.estimatedBytes : 0,
                message: ok ? "Удалено напрямую (O_NOFOLLOW)." : (errMsg ?? "Ошибка удаления.")
            )

        case .nativeCommand(let executable, let arguments, let display):
            let out = ShellRunner.run(executable: executable, arguments: arguments, timeoutSeconds: 120)
            let ok = out.exitCode == 0
            let summary = ok
                ? "Выполнено: \(display)"
                : "Ошибка (\(out.exitCode)): \(out.stderr.prefix(200))"
            return CleanupItemResult(
                findingId: finding.id,
                path: finding.path,
                action: finding.action,
                dryRun: false,
                succeeded: ok,
                estimatedBytes: ok ? finding.estimatedBytes : 0,
                message: summary
            )

        case .launchdBootoutAndTrash(let label, let plistPath):
            let uid = getuid()
            _ = ShellRunner.run(
                executable: "/bin/launchctl",
                arguments: ["bootout", "gui/\(uid)/\(label)"],
                timeoutSeconds: 10
            )
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: plistPath), resultingItemURL: nil)
                return CleanupItemResult(
                    findingId: finding.id,
                    path: plistPath,
                    action: finding.action,
                    dryRun: false,
                    succeeded: true,
                    estimatedBytes: finding.estimatedBytes,
                    message: "Агент \(label) выгружен через launchctl bootout и перенесён в Корзину."
                )
            } catch {
                return CleanupItemResult(
                    findingId: finding.id,
                    path: plistPath,
                    action: finding.action,
                    dryRun: false,
                    succeeded: false,
                    estimatedBytes: 0,
                    message: "Не удалось перенести plist: \(error.localizedDescription)"
                )
            }
        }
    }

    /// Safe non-symlink-following recursive unlink that unlocks `UF_IMMUTABLE` (`chflags nouchg`)
    /// and adds `u+w` on read-only cache directories (such as Go module caches).
    public func safeRecursiveUnlink(path: String) -> (Bool, String?) {
        let safetyCheck = safetyGuard.isPathSafeToMutate(path)
        guard safetyCheck.safe else {
            return (false, safetyCheck.reason)
        }

        var st = stat()
        guard lstat(path, &st) == 0 else {
            return (false, "Путь не найден.")
        }

        let fileType = st.st_mode & S_IFMT
        // If it's a symlink or regular file, unlink directly without following
        if fileType != S_IFDIR {
            _ = chflags(path, 0)
            _ = chmod(path, 0o600)
            if unlink(path) == 0 {
                return (true, nil)
            }
            return (false, String(cString: strerror(errno)))
        }

        // Directory: unlock, iterate entries without following symlinks (O_NOFOLLOW)
        _ = chflags(path, 0)
        _ = chmod(path, 0o700)

        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else {
            return (false, "Не удалось открыть директорию (O_NOFOLLOW): \(String(cString: strerror(errno)))")
        }

        guard let dir = fdopendir(fd) else {
            close(fd)
            return (false, "fdopendir failed")
        }

        var childNames: [String] = []
        while let entryPtr = readdir(dir) {
            let name = withUnsafePointer(to: &entryPtr.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                    String(cString: $0)
                }
            }
            if name == "." || name == ".." { continue }
            childNames.append(name)
        }
        closedir(dir) // also closes fd

        var firstError: String?
        for child in childNames {
            let childPath = (path as NSString).appendingPathComponent(child)
            var childStat = stat()
            guard lstat(childPath, &childStat) == 0 else { continue }
            if (childStat.st_mode & S_IFMT) == S_IFDIR {
                let (ok, err) = safeRecursiveUnlink(path: childPath)
                if !ok && firstError == nil { firstError = err }
            } else {
                _ = chflags(childPath, 0)
                if (childStat.st_mode & S_IFMT) != S_IFLNK {
                    _ = chmod(childPath, 0o600)
                }
                if unlink(childPath) != 0 && firstError == nil {
                    firstError = String(cString: strerror(errno))
                }
            }
        }

        if rmdir(path) != 0 {
            let err = String(cString: strerror(errno))
            return (false, firstError ?? err)
        }
        return (true, nil)
    }

    /// Exports a transparent, reviewable bash script for power users who prefer running commands manually.
    public func exportShellScript(for findings: [Finding]) -> String {
        var lines: [String] = [
            "#!/usr/bin/env bash",
            "# Generated by CliCla — review before running!",
            "set -euo pipefail",
            ""
        ]

        for f in findings where !f.isBlockedBySafety {
            let q = shellQuote(f.path)
            lines.append("# [\(f.risk.rawValue)] \(f.displayName) (\(ByteFormat.string(f.estimatedBytes, approximate: f.isApproximateSize)))")
            switch f.action {
            case .moveToTrash:
                lines.append("osascript -e 'tell application \"Finder\" to delete POSIX file \"\(f.path.replacingOccurrences(of: "\"", with: "\\\""))\"'")
            case .directUnlink:
                lines.append("chflags -R nouchg \(q) 2>/dev/null || true")
                lines.append("chmod -R u+w \(q) 2>/dev/null || true")
                lines.append("rm -rf \(q)")
            case .nativeCommand(_, _, let display):
                lines.append(display)
            case .launchdBootoutAndTrash(let label, let plistPath):
                let pq = shellQuote(plistPath)
                lines.append("launchctl bootout \"gui/$(id -u)/\(label)\" 2>/dev/null || true")
                lines.append("rm -f \(pq)")
            }
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    private func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func log(finding: Finding, result: CleanupItemResult) async {
        await auditLogger.record(
            AuditEntry(
                dryRun: result.dryRun,
                path: finding.path,
                actionDescription: finding.action.displayName,
                risk: finding.risk,
                source: finding.source,
                estimatedBytes: result.estimatedBytes,
                succeeded: result.succeeded,
                message: result.message
            )
        )
    }
}
