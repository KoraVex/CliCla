import Foundation

/// The project a folder belongs to. Works for any stack: the borders come from Git, manifests and workspace files.
public struct ProjectIdentity: Codable, Sendable, Hashable {
    public let root: String
    /// Set for a checkout made by `git worktree add`.
    public let mainCheckout: String?

    public var name: String {
        let own = (root as NSString).lastPathComponent
        return mainCheckout.map { ($0 as NSString).lastPathComponent + " · " + own } ?? own
    }

    static let manifests: Set<String> = [
        "package.json", "Cargo.toml", "Package.swift", "go.mod", "pubspec.yaml", "pyproject.toml", "requirements.txt",
        "setup.py", "Pipfile", "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts", "pom.xml",
        "Podfile", "Gemfile", "composer.json", "CMakeLists.txt", "Makefile", "mix.exs", "deno.json", "platformio.ini",
        "angular.json", "build.sbt", "stack.yaml", "dune-project", "build.zig", "project.godot"
    ]
    private static let workspaces = ["settings.gradle", "settings.gradle.kts", "pnpm-workspace.yaml", "lerna.json",
                                     "go.work", "nx.json", "turbo.json", "melos.yaml"]
    /// Installed packages and build output carry manifests of their own.
    private static let foreign: Set<String> = [
        "node_modules", "site-packages", "Pods", ".build", ".venv", "venv", "vendor", "target", "build", "dist", "DerivedData",
        ".gradle", ".dart_tool", ".next", ".git", ".Trash", "Carthage", "bower_components", ".tox", ".terraform"
    ]

    static func marks(_ name: String) -> Bool { name == ".git" || manifests.contains(name) }

    /// Folders of the user, not of programs: `~/Library` and hidden folders at the top of the home folder are skipped.
    static func isUserFolder(_ path: String, home: String) -> Bool {
        guard path.hasPrefix(home + "/"), !path.hasPrefix(home + "/Library/") else { return false }
        let parts = path.dropFirst(home.count + 1).split(separator: "/").map(String.init)
        guard let first = parts.first, first != "Library", !first.hasPrefix(".") else { return false }
        return !parts.contains(where: foreign.contains) && !parts.contains { $0.hasSuffix(".app") }
    }

    static func locate(_ path: String, home: String = NSHomeDirectory()) -> ProjectIdentity? {
        func has(_ folder: String, _ name: String) -> Bool {
            var st = stat()
            return lstat(folder + "/" + name, &st) == 0
        }
        var folder = path, nearest: String?, workspace: String?
        while folder != "/", folder != home, !folder.isEmpty {
            if let checkout = checkout(folder) { return checkout }
            if nearest == nil, manifests.contains(where: { has(folder, $0) }) { nearest = folder }
            if nearest != nil, isWorkspace(folder, has: has) { workspace = folder }
            folder = (folder as NSString).deletingLastPathComponent
        }
        return (workspace ?? nearest).map { ProjectIdentity(root: $0, mainCheckout: nil) }
    }

    private static func checkout(_ folder: String) -> ProjectIdentity? {
        let link = folder + "/.git"
        var st = stat()
        guard lstat(link, &st) == 0 else { return nil }
        if st.st_mode & S_IFMT == S_IFDIR { return ProjectIdentity(root: folder, mainCheckout: nil) }
        guard st.st_mode & S_IFMT == S_IFREG, st.st_size > 0, st.st_size < 8192 else { return nil }
        let main = gitFolder(folder).flatMap { record -> String? in
            let parent = (record as NSString).deletingLastPathComponent
            guard (parent as NSString).lastPathComponent == "worktrees" else { return nil } // a submodule
            let git = (parent as NSString).deletingLastPathComponent
            return (git as NSString).lastPathComponent == ".git" ? (git as NSString).deletingLastPathComponent : nil
        }
        return ProjectIdentity(root: folder, mainCheckout: main)
    }

    /// `.git` itself, or the folder a worktree and a submodule point to.
    static func gitFolder(_ root: String) -> String? {
        let link = root + "/.git"
        if CacheCatalog.isDirectory(link) { return link }
        guard let text = try? String(contentsOfFile: link, encoding: .utf8), text.hasPrefix("gitdir:") else { return nil }
        let target = text.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
        return target.hasPrefix("/") ? target : URL(fileURLWithPath: root + "/" + target).standardized.path
    }

    private static func isWorkspace(_ folder: String, has: (String, String) -> Bool) -> Bool {
        if workspaces.contains(where: { has(folder, $0) }) { return true }
        func mentions(_ file: String, _ text: String) -> Bool {
            var st = stat()
            guard lstat(folder + "/" + file, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size < 1_000_000 else { return false }
            return (try? String(contentsOfFile: folder + "/" + file, encoding: .utf8))?.contains(text) == true
        }
        return mentions("package.json", "\"workspaces\"") || mentions("Cargo.toml", "[workspace]")
    }
}
