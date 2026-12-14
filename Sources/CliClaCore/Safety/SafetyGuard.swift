import Foundation
import Darwin

/// Deterministic safety layer that ALWAYS overrides AI and rules.
/// Enforces:
/// 1. Hard StopList checked via `realpath()` (prevents symlink escape).
/// 2. LLM Risk Cap: `.aiEstimate` can NEVER be Risk A or auto-selected.
/// 3. Dirty Git / unpushed commits -> forced to Risk C (Personal).
/// 4. Open file descriptors -> downgraded from Risk A to Risk B with process warning.
public struct SafetyGuard: Sendable {
    public let homeDirectory: String

    public init(homeDirectory: String = NSHomeDirectory()) {
        self.homeDirectory = homeDirectory
    }

    public var hardStopExactPaths: Set<String> {
        [
            "/", "/System", "/usr", "/bin", "/sbin", "/etc", "/var", "/private",
            "/Library", "/Applications", "/Users",
            homeDirectory,
            "\(homeDirectory)/Library",
            "\(homeDirectory)/Library/Application Support",
            "\(homeDirectory)/Library/Caches",
            "\(homeDirectory)/Library/Preferences",
            "\(homeDirectory)/Desktop",
            "\(homeDirectory)/Documents",
            "\(homeDirectory)/Downloads",
            "\(homeDirectory)/Pictures",
            "\(homeDirectory)/Movies",
            "\(homeDirectory)/Music"
        ]
    }

    public var hardStopPrefixes: [String] {
        [
            "/System/",
            "/usr/bin/",
            "/usr/sbin/",
            "/sbin/",
            "/bin/",
            "\(homeDirectory)/Library/Keychains",
            "\(homeDirectory)/Library/Mail",
            "\(homeDirectory)/Library/Messages",
            "\(homeDirectory)/Pictures/Photos Library.photoslibrary",
            "\(homeDirectory)/.ssh",
            "\(homeDirectory)/.gnupg",
            "\(homeDirectory)/.aws",
            "\(homeDirectory)/.kube"
        ]
    }

    /// Resolves symlinks via `realpath()` and verifies the target is NOT protected.
    public func isPathSafeToMutate(_ rawPath: String) -> (safe: Bool, reason: String?) {
        let expanded = (rawPath as NSString).expandingTildeInPath

        // 1. Check raw path before resolving
        if let reason = matchStopList(expanded) {
            return (false, reason)
        }

        // 2. Check lstat: refuse deleting a symlink whose target points to a protected path
        var resolvedBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
        if realpath(expanded, &resolvedBuf) != nil {
            let resolved = String(decoding: resolvedBuf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if let reason = matchStopList(resolved) {
                return (false, "Симлинк ведёт в защищённый путь (\(resolved)): \(reason)")
            }
        }

        return (true, nil)
    }

    private func matchStopList(_ path: String) -> String? {
        let clean = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        if hardStopExactPaths.contains(clean) {
            return "Защищённая корневая или системная директория."
        }
        for prefix in hardStopPrefixes {
            let cleanPrefix = prefix.hasSuffix("/") ? String(prefix.dropLast()) : prefix
            if clean == cleanPrefix || clean.hasPrefix(cleanPrefix + "/") {
                return "Защищённый системный или приватный путь (\(cleanPrefix))."
            }
        }
        return nil
    }

    /// Applies all safety invariants to a list of findings.
    public func enforce(on findings: [Finding]) -> [Finding] {
        findings.map { enforce(on: $0) }
    }

    public func enforce(on finding: Finding) -> Finding {
        var f = finding

        // Native commands (brew, simctl, tmutil) target system managers, not raw rm -rf on the path
        let isNativeCmd: Bool
        if case .nativeCommand = f.action {
            isNativeCmd = true
        } else {
            isNativeCmd = false
        }

        if !isNativeCmd {
            let check = isPathSafeToMutate(f.path)
            if !check.safe {
                f.isBlockedBySafety = true
                f.isSelected = false
                f.risk = .personal
                if let reason = check.reason {
                    f.warnings.append("Заблокировано SafetyGuard: \(reason)")
                }
                return f
            }
        }

        // 2. LLM Risk Cap: AI-only findings can NEVER be Risk A or auto-selected
        if f.source == .aiEstimate {
            if f.risk == .safe {
                f.risk = .review
            }
            f.isSelected = false
        }

        // 3. Git dirty / unpushed commits -> force Risk C (Personal)
        if f.context.isGitDirty || f.context.hasUnpushedCommits {
            f.risk = .personal
            f.isSelected = false
            var details: [String] = []
            if f.context.isGitDirty { details.append("незакоммиченные изменения") }
            if f.context.hasUnpushedCommits { details.append("неотправленные коммиты") }
            f.warnings.append("Git-репозиторий содержит \(details.joined(separator: " и ")) — переведено в Группу C.")
        }

        // 4. Open file descriptors -> downgrade Risk A to Risk B and warn user
        if !f.context.openByProcesses.isEmpty {
            if f.risk == .safe {
                f.risk = .review
            }
            f.isSelected = false
            let procs = f.context.openByProcesses.prefix(4).joined(separator: ", ")
            f.warnings.append("Используется запущенным процессом (\(procs)) — закройте приложение перед очисткой.")
        }

        return f
    }
}
