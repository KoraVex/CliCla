import Foundation

/// Local classification. Only coarse signals enter the provider contract.
struct LocalEvidence {
    let protected: Bool
    let reproducible: Bool
    let inCacheTree: Bool
    let recentlyModified: Bool

    init(_ node: ScannedNode, context: EnrichmentContext, now: Date = Date()) {
        let home = NSHomeDirectory()
        let path = node.path
        let isCache = path.hasPrefix(home + "/Library/Caches/") || path.hasPrefix(home + "/.cache/")
        let hasState = node.containsPrivateState || node.containsRepository || node.inaccessibleCount > 0
            || context.hasGitRepo || context.isGitDirty || context.hasUnpushedCommits
            || !context.openByProcesses.isEmpty
        protected = hasState
        inCacheTree = isCache
        recentlyModified = now.timeIntervalSince(node.lastModified) < 7 * 86400
        let parent = (path as NSString).deletingLastPathComponent
        func has(_ file: String) -> Bool {
            var st = stat()
            return lstat(parent + "/" + file, &st) == 0 && st.st_mode & S_IFMT == S_IFREG
        }
        let pinned = node.name == "node_modules" && has("package.json")
            && ["package-lock.json", "pnpm-lock.yaml", "yarn.lock"].contains(where: has)
        let cache = isCache && ["GPUCache", "Code Cache", "node-gyp", "pip", "go-build"].contains(node.name)
        reproducible = node.isDirectory && !hasState && (pinned || cache)
    }
}
