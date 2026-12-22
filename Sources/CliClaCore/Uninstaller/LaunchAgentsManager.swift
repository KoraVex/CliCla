import Foundation
import Darwin

public struct LaunchAgentItem: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String { plistPath }
    public let label: String
    public let plistPath: String
    public let programPath: String?
    public let programExists: Bool
    public let runAtLoad: Bool
    public let keepAlive: Bool
    public let isLoaded: Bool

    public init(
        label: String,
        plistPath: String,
        programPath: String?,
        programExists: Bool,
        runAtLoad: Bool,
        keepAlive: Bool,
        isLoaded: Bool
    ) {
        self.label = label
        self.plistPath = plistPath
        self.programPath = programPath
        self.programExists = programExists
        self.runAtLoad = runAtLoad
        self.keepAlive = keepAlive
        self.isLoaded = isLoaded
    }
}

/// Manages user-level macOS LaunchAgents (`~/Library/LaunchAgents`).
/// Detects broken/orphaned agents whose target binary no longer exists and unloads
/// safely via modern `launchctl bootout gui/<uid>/<label>`.
public final class LaunchAgentsManager: Sendable {
    private let homeDirectory: String

    public init(homeDirectory: String = NSHomeDirectory()) {
        self.homeDirectory = homeDirectory
    }

    public func listUserAgents() -> [LaunchAgentItem] {
        let dir = (homeDirectory as NSString).appendingPathComponent("Library/LaunchAgents")
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir) else {
            return []
        }

        let loadedLabels = fetchLoadedLabels()
        var items: [LaunchAgentItem] = []

        for file in files where file.hasSuffix(".plist") {
            let fullPath = (dir as NSString).appendingPathComponent(file)
            guard let dict = NSDictionary(contentsOfFile: fullPath) else { continue }

            let label = (dict["Label"] as? String) ?? (file as NSString).deletingPathExtension
            let prog: String? = (dict["Program"] as? String)
                ?? (dict["ProgramArguments"] as? [String])?.first
            let exists = prog.map { !Self.isMissing($0) } ?? true
            let runAtLoad = (dict["RunAtLoad"] as? Bool) ?? false
            let keepAlive: Bool
            if let b = dict["KeepAlive"] as? Bool {
                keepAlive = b
            } else if dict["KeepAlive"] != nil {
                keepAlive = true
            } else {
                keepAlive = false
            }

            items.append(
                LaunchAgentItem(
                    label: label,
                    plistPath: fullPath,
                    programPath: prog,
                    programExists: exists,
                    runAtLoad: runAtLoad,
                    keepAlive: keepAlive,
                    isLoaded: loadedLabels.contains(label)
                )
            )
        }

        return items.sorted {
            if $0.programExists != $1.programExists {
                return !$0.programExists // Broken agents first!
            }
            return $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending
        }
    }

    public func buildRemovalFinding(for agent: LaunchAgentItem) -> Finding {
        Finding(
            path: agent.plistPath,
            displayName: "LaunchAgent: \(agent.label)",
            category: "Автозагрузка",
            estimatedBytes: 4096,
            risk: agent.programExists ? .review : .safe,
            source: .leftoverGraph,
            explanation: agent.programExists
                ? "Пользовательский агент автозагрузки (\(agent.programPath ?? "без пути"))."
                : "Битый агент — целевой файл отсутствует: \(agent.programPath ?? "—").",
            consequence: "Агент будет выгружен через `launchctl bootout` и перенесён в Корзину.",
            action: .launchdBootoutAndTrash(label: agent.label, plistPath: agent.plistPath),
            isSelected: !agent.programExists
        )
    }

    /// True only when the file is certainly gone. launchd finds a bare name like `node` through its own search path,
    /// and a program on a disconnected disk or in an unreadable folder may be fine.
    static func isMissing(_ program: String) -> Bool {
        guard program.hasPrefix("/") else { return false }
        let parts = program.split(separator: "/")
        if parts.count > 1, parts[0] == "Volumes", !FileManager.default.fileExists(atPath: "/Volumes/\(parts[1])") { return false }
        var st = stat()
        return stat(program, &st) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }

    /// Unloads the agent. One that is not loaded is already in the wanted state.
    static func unload(_ label: String) -> (ok: Bool, error: String) {
        let target = "gui/\(getuid())/\(label)"
        let out = ShellRunner.run(executable: "/bin/launchctl", arguments: ["bootout", target], timeoutSeconds: 10)
        if out.exitCode == 0 { return (true, "") }
        // 113: launchd knows no such service. Any other answer means the agent may still run.
        let state = ShellRunner.run(executable: "/bin/launchctl", arguments: ["print", target], timeoutSeconds: 5)
        return (state.exitCode == 113, out.stderr)
    }

    private func fetchLoadedLabels() -> Set<String> {
        let out = ShellRunner.run(executable: "/bin/launchctl", arguments: ["list"], timeoutSeconds: 5)
        guard out.exitCode == 0 else { return [] }
        var labels = Set<String>()
        for line in out.stdout.split(separator: "\n").dropFirst() {
            let cols = line.split(separator: "\t")
            if let last = cols.last {
                labels.insert(String(last))
            }
        }
        return labels
    }
}
