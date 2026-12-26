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
            "/Library", "/Applications", "/Users", "/Users/Shared", "/private/var", "/private/etc", "/private/tmp", "/tmp",
            homeDirectory,
            "\(homeDirectory)/Library",
            "\(homeDirectory)/Library/Application Support",
            "\(homeDirectory)/Library/Caches",
            "\(homeDirectory)/Library/Preferences",
            "\(homeDirectory)/Library/Developer",
            "\(homeDirectory)/Library/Containers",
            "\(homeDirectory)/Library/Group Containers",
            "\(homeDirectory)/Library/Application Scripts",
            "\(homeDirectory)/Library/Mobile Documents",
            "\(homeDirectory)/Library/CloudStorage",
            "\(homeDirectory)/Library/Fonts",
            "\(homeDirectory)/Library/LaunchAgents",
            "\(homeDirectory)/.config",
            "\(homeDirectory)/.local",
            "\(homeDirectory)/.local/share",
            "\(homeDirectory)/Applications",
            "\(homeDirectory)/Public",
            "/Volumes", "/opt", "/opt/homebrew", "/usr/local",
            "\(homeDirectory)/Desktop",
            "\(homeDirectory)/Documents",
            "\(homeDirectory)/Downloads",
            "\(homeDirectory)/Pictures",
            "\(homeDirectory)/Movies",
            "\(homeDirectory)/Music"
        ]
    }

    /// Every direct child is a whole iCloud container, cloud account or disk.
    /// Removing one from a synced folder removes it on the other devices too.
    var hardStopParents: Set<String> {
        ["\(homeDirectory)/Library/Mobile Documents", "\(homeDirectory)/Library/CloudStorage", "/Volumes"]
    }

    public var hardStopPrefixes: [String] {
        [
            "/System/",
            "/usr/bin/",
            "/usr/sbin/",
            "/sbin/",
            "/bin/",
            "\(homeDirectory)/Library/Application Support/MobileSync",
            "\(homeDirectory)/Library/Developer/CoreDevice",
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

        guard expanded.hasPrefix("/"), !expanded.utf8.contains(0),
              !expanded.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            return (false, "Недопустимый путь.")
        }

        // 1. Check raw path before resolving
        if let reason = matchStopList(expanded) {
            return (false, reason)
        }

        // 2. Require the resolved target to be available and outside the stop list.
        var resolvedBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(expanded, &resolvedBuf) != nil else {
            return (false, "Путь не удалось разрешить.")
        }
        guard let resolved = resolvedBuf.withUnsafeBufferPointer({ String(validatingCString: $0.baseAddress!) }) else {
            return (false, "Не удалось прочитать путь.")
        }
        if let reason = matchStopList(resolved) {
            return (false, "Симлинк ведёт в защищённый путь (\(resolved)): \(reason)")
        }

        return (true, nil)
    }

    /// The same stop list for a path that does not exist yet, such as the place an item returns to.
    func stopReason(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.utf8.contains(0),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return "Недопустимый путь." }
        return matchStopList(path)
    }

    private func matchStopList(_ path: String) -> String? {
        let clean = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        if hardStopExactPaths.contains(where: { $0.lowercased() == clean.lowercased() }) {
            return "Защищённая корневая или системная директория."
        }
        let parent = (clean as NSString).deletingLastPathComponent.lowercased()
        if hardStopParents.contains(where: { $0.lowercased() == parent }) {
            return "Корень облачного хранилища или диска."
        }
        // The library is named differently in every system language.
        if clean.lowercased().split(separator: "/").contains(where: { $0.hasSuffix(".photoslibrary") }) {
            return "Медиатека приложения «Фото»."
        }
        for prefix in hardStopPrefixes {
            let cleanPrefix = prefix.hasSuffix("/") ? String(prefix.dropLast()) : prefix
            if clean.lowercased() == cleanPrefix.lowercased() || clean.lowercased().hasPrefix(cleanPrefix.lowercased() + "/") {
                return "Защищённый системный или приватный путь (\(cleanPrefix))."
            }
        }
        return nil
    }

    /// Only Time Machine operates on a virtual target, never on a removable item.
    func isSnapshotCommand(_ finding: Finding) -> Bool {
        guard case let .nativeCommand(bin, args, _) = finding.action,
              finding.source == .systemCollector, bin == "/usr/bin/tmutil" else { return false }
        return (finding.path == "/" && args == ["thinlocalsnapshots", "/", "10000000000", "4"])
            || (finding.path == "/.MobileBackups" && args == ["thinlocalsnapshots", "/", "999999999999", "4"])
    }

    private func isAllowedCommand(_ finding: Finding) -> Bool {
        guard case let .nativeCommand(bin, args, _) = finding.action else { return false }
        if isSnapshotCommand(finding) { return true }
        if ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"].contains(bin) {
            return finding.source == .deterministicRule && finding.path == "\(homeDirectory)/.ollama/models/blobs"
                && args.count == 2 && args[0] == "rm" && !args[1].isEmpty && !args[1].hasPrefix("-")
                && !args[1].utf8.contains(0)
        }
        guard finding.source == .systemCollector else { return false }
        switch bin {
        case "/usr/bin/xcrun":
            return finding.path == "\(homeDirectory)/Library/Developer/CoreSimulator/Devices"
                && args == ["simctl", "delete", "unavailable"]
        case "/opt/homebrew/bin/docker", "/usr/local/bin/docker":
            return finding.path == "\(homeDirectory)/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"
                && args == ["system", "prune", "-f"]
        case "/opt/homebrew/bin/brew", "/usr/local/bin/brew":
            return args == ["cleanup", "--prune=all"]
        default:
            return false
        }
    }

    /// Applies all safety invariants to a list of findings.
    public func enforce(on findings: [Finding]) -> [Finding] {
        findings.map { enforce(on: $0) }
    }

    public func enforce(on finding: Finding) -> Finding {
        var f = finding

        if case .nativeCommand = f.action, !isAllowedCommand(f) {
            f.isBlockedBySafety = true
            f.warnings.append("Неподдерживаемая команда или цель.")
        }
        if !isSnapshotCommand(f) {
            let check = isPathSafeToMutate(f.path)
            if !check.safe {
                f.isBlockedBySafety = true
                f.isSelected = false
                // Keep the classification of an unavailable preview separate from execution eligibility.
                if f.scannedIdentity != nil || matchStopList(f.path) != nil { f.risk = .personal }
                if let reason = check.reason { f.warnings.append("Заблокировано SafetyGuard: \(reason)") }
            }
        }

        if case .launchdBootoutAndTrash(_, let plist) = f.action, plist != f.path {
            f.isBlockedBySafety = true
            f.warnings.append("Путь агента не совпадает с проверенным путём.")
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
            f.warnings.append("Git-репозиторий содержит \(details.joined(separator: " и ")) — удаление закрыто.")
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

        if f.risk == .personal || f.isBlockedBySafety {
            f.isBlockedBySafety = true
            f.isSelected = false
        }
        return f
    }
}
