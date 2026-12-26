import Foundation

/// Every project found on the way through the home folder, and what it still needs.
struct ProjectRegistry: Sendable {
    struct Entry: Sendable {
        let project: ProjectIdentity
        let folders: [String]
        let lastActivity: Date
    }
    let entries: [Entry]
    let gradleVersions: Set<String>
    /// Needed by Git worktrees and by no main checkout.
    let worktreeGradleVersions: Set<String>

    init(entries: [Entry] = [], gradleVersions: Set<String> = [], worktreeGradleVersions: Set<String> = []) {
        self.entries = entries
        self.gradleVersions = gradleVersions
        self.worktreeGradleVersions = worktreeGradleVersions.subtracting(gradleVersions)
    }

    static func build(folders: [String], home: String = NSHomeDirectory(), token: ScanCancellationToken? = nil) -> ProjectRegistry {
        let own = Set(folders).filter { ProjectIdentity.isUserFolder($0, home: home) }.sorted()
        var byProject: [ProjectIdentity: [String]] = [:]
        for folder in own {
            if let project = ProjectIdentity.locate(folder, home: home) { byProject[project, default: []].append(folder) }
        }
        let list = byProject.sorted { $0.key.root < $1.key.root }
        let dates = concurrentMap(list) { token?.isCancelled == true ? Date() : lastActivity($0.key.root) }
        var versions = Set<String>(), inWorktrees = Set<String>()
        for (project, folders) in byProject { for folder in folders {
            let file = folder + "/gradle/wrapper/gradle-wrapper.properties"
            guard let text = try? String(contentsOfFile: file, encoding: .utf8),
                  let match = text.firstMatch(of: /gradle-([0-9][0-9.]*[0-9])[^\/\n]*\.zip/) else { continue }
            if project.mainCheckout == nil { versions.insert(String(match.1)) } else { inWorktrees.insert(String(match.1)) }
        } }
        return ProjectRegistry(entries: zip(list, dates).map { Entry(project: $0.key, folders: $0.value, lastActivity: $1) },
                               gradleVersions: versions, worktreeGradleVersions: inWorktrees)
    }

    static func lastActivity(_ root: String) -> Date {
        var newest = Date.distantPast
        if let git = ProjectIdentity.gitFolder(root) {
            for name in ["index", "HEAD", "logs/HEAD"] {
                var st = stat()
                if lstat(git + "/" + name, &st) == 0 { newest = max(newest, Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec))) }
            }
        }
        return ProjectArtifactsScanner().projectLastActivityDate(projectPath: root, fallback: newest)
    }

    /// Which projects mention these exact texts in their own files. nil when some project could not be searched.
    /// Archives and changelogs describe the past, so they do not count.
    func mentions(of tokens: Set<String>, token: ScanCancellationToken? = nil) -> [String: [Entry]]? {
        guard !tokens.isEmpty else { return [:] }
        let searched = entries.filter { $0.project.mainCheckout == nil }
        let found = concurrentMap(searched) { entry -> Set<String>? in
            var texts = Set<String>(), pending = tokens
            // Printed matches never overlap, so a name whose beginning was swallowed by another one is searched again.
            while !pending.isEmpty {
                guard token?.isCancelled != true, let hits = Self.search(entry.project.root, pending) else { return nil }
                texts.formUnion(hits)
                let left = pending.filter { name in
                    !texts.contains { $0.contains(name) } && hits.contains { Self.canSwallow($0, name) }
                }
                guard left.count < pending.count else { return nil }
                pending = left
            }
            return texts
        }
        var result: [String: [Entry]] = [:]
        for (entry, texts) in zip(searched, found) {
            guard let texts else { return nil }
            // A longer match hides the shorter one inside it.
            for wanted in tokens where texts.contains(where: { $0.contains(wanted) }) { result[wanted, default: []].append(entry) }
        }
        return result
    }

    /// The given texts as they occur in the project. nil when Git did not finish.
    private static func search(_ root: String, _ texts: Set<String>) -> Set<String>? {
        let scope = ProjectIdentity.gitFolder(root) != nil ? "--untracked" : "--no-index"
        let out = Git.run(root, ["grep", scope, "-h", "-o", "-I", "-F", "--no-color"] + texts.sorted().flatMap { ["-e", $0] }
            + ["--", ".", ":(exclude,icase)**/archive/**", ":(exclude,icase)**/_archive/**", ":(exclude,icase)**/changelog*",
               ":(exclude)**/node_modules/**", ":(exclude)**/.venv/**", ":(exclude)**/venv/**", ":(exclude)**/build/**",
               ":(exclude).claude/worktrees/**"], timeout: 8)
        switch out.exitCode {
        case 0: return Set(out.stdout.split(separator: "\n").map(String.init))
        case 1: return []
        default: return nil
        }
    }

    /// The end of the match is the beginning of the name.
    static func canSwallow(_ match: String, _ name: String) -> Bool {
        (1...max(1, min(match.count, name.count))).contains { match.suffix($0) == name.prefix($0) }
    }
}
