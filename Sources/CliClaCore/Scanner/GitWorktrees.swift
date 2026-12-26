import Foundation

/// Extra checkouts made by `git worktree add`. AI agents leave them behind, each with its own build folders.
/// Read-only: only Git can remove one without leaving broken records, so the command is shown, never run.
enum GitWorktrees {
    static func findings(repositories: [String], scanner: DiskScanner, openFiles: ContextEnricher.OpenFilesSnapshot,
                         minBytes: Int64 = 10 * 1024 * 1024, token: ScanCancellationToken? = nil) -> [Finding] {
        let pairs = Array(Set(repositories)).sorted().flatMap { repo in linked(to: repo).map { (repo, $0) } }
        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            private(set) var items: [Finding] = []
            func add(_ item: Finding) { lock.withLock { items.append(item) } }
        }
        let box = Box()
        DispatchQueue.concurrentPerform(iterations: pairs.count) { index in
            let (repo, path) = pairs[index]
            guard token?.isCancelled != true, let node = scanner.measurePath(path, token: token),
                  node.allocatedBytes >= minBytes else { return }
            let processes = openFiles.processesUsing(prefix: path)
            let state = processes.isEmpty ? state(of: path, repository: repo) : .busy
            box.add(Finding(
                path: path, displayName: "Рабочая копия · " + node.name, category: "Рабочие копии Git",
                estimatedBytes: node.allocatedBytes, isApproximateSize: node.hasHardlinksDeduplicated,
                risk: .personal, source: .deterministicRule, explanation: state.rawValue,
                consequence: state == .merged
                    ? "Удалите командой git worktree remove. Файлы вне Git, например .env, исчезнут вместе с папкой."
                    : "Оставьте копию, пока работа в ней не закончена.",
                action: .moveToTrash, context: EnrichmentContext(openByProcesses: processes, hasGitRepo: true),
                isBlockedBySafety: true))
        }
        return box.items.sorted { $0.estimatedBytes > $1.estimatedBytes }
    }

    enum State: String {
        case merged = "Изменений нет, все коммиты уже есть в основной копии."
        case unmerged = "Есть коммиты, которых нет в основной копии."
        case dirty = "Есть незакоммиченные изменения."
        case busy = "Копия сейчас используется."
        case unknown = "Состояние копии не удалось проверить."
    }

    /// Locked and already deleted worktrees are left out.
    static func linked(to repository: String) -> [String] {
        let records = repository + "/.git/worktrees"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: records) else { return [] }
        return names.sorted().compactMap { name in
            let record = records + "/" + name
            guard !FileManager.default.fileExists(atPath: record + "/locked"),
                  let text = try? String(contentsOfFile: record + "/gitdir", encoding: .utf8) else { return nil }
            var link = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !link.hasPrefix("/") { link = URL(fileURLWithPath: record + "/" + link).standardized.path }
            var st = stat()
            guard link.hasSuffix("/.git"), lstat(link, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { return nil }
            return (link as NSString).deletingLastPathComponent
        }
    }

    static func state(of path: String, repository: String) -> State {
        func git(_ folder: String, _ arguments: [String]) -> ShellOutput {
            ShellRunner.run(executable: "/usr/bin/git",
                arguments: ["--no-optional-locks", "-c", "core.fsmonitor=false", "-C", folder] + arguments, timeoutSeconds: 5)
        }
        let status = git(path, ["status", "--porcelain"])
        guard status.exitCode == 0 else { return .unknown }
        guard status.stdout.isEmpty else { return .dirty }
        let head = git(path, ["rev-parse", "--verify", "HEAD"])
        guard head.exitCode == 0 else { return .unknown }
        let commit = head.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        switch git(repository, ["merge-base", "--is-ancestor", commit, "HEAD"]).exitCode {
        case 0: return .merged
        case 1: return .unmerged
        default: return .unknown
        }
    }
}
