import Foundation
import AppKit

public enum ScheduledCachePolicy {
    static let owners = ["GitHub Desktop":"com.github.GitHubClient", "Codex":"com.openai.codex", "Claude":"com.anthropic.claudefordesktop",
        "Code":"com.microsoft.VSCode", "Slack":"com.tinyspeck.slackmacgap",
        "Cursor":"com.todesktop.230313mzl4w4u92", "Antigravity":"com.google.antigravity",
        "Discord":"com.hnc.Discord", "Notion":"notion.id", "Figma":"com.figma.Desktop"]
    static func owner(_ path: String, home: String = NSHomeDirectory()) -> String? {
        let leaf = (path as NSString).lastPathComponent
        guard ["Code Cache","GPUCache","GraphiteDawnCache","DawnGraphiteCache","DawnWebGPUCache"].contains(leaf) else { return nil }
        return owners.first { "\(home)/Library/Application Support/\($0.key)/\(leaf)".utf8.elementsEqual(path.utf8) }?.value
    }

    public static func candidate(_ item: Finding) -> Bool {
        guard case .moveToTrash = item.action else { return false }
        return item.source == .deterministicRule && item.risk == .safe && !item.isBlockedBySafety &&
            item.scannedIdentity != nil && owner(item.path) != nil
    }

    static func stale(_ path: String, now: Date) -> Bool {
        let cutoff = now.timeIntervalSince1970 - 7 * 86400
        func valid(_ name: String, directory: Bool) -> Bool {
            var s = stat()
            guard lstat(name, &s) == 0, s.st_uid == getuid(),
                  s.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG),
                  directory || s.st_nlink == 1 else { return false }
            return Double(max(s.st_mtimespec.tv_sec, s.st_ctimespec.tv_sec, directory ? 0 : s.st_atimespec.tv_sec)) < cutoff
        }
        let fm = FileManager.default
        guard CacheCatalog.isDirectory(path), valid(path, directory: true),
              let entries = try? fm.contentsOfDirectory(atPath: path),
              !entries.isEmpty, entries.count <= 4096 else { return false }
        if path.hasSuffix("/Code Cache") {
            guard Set(entries).isSubset(of: ["js", "wasm"]) else { return false }
            return entries.allSatisfy { kind in
                let child = path + "/" + kind
                guard valid(child, directory: true), CacheCatalog.isDirectory(child),
                      let files = try? fm.contentsOfDirectory(atPath: child),
                      files.count <= 4096, files.contains("index") else { return false }
                return files.allSatisfy { file in
                    let full = child + "/" + file
                    if file == "index-dir" {
                        return valid(full, directory: true) && CacheCatalog.isDirectory(full) &&
                            (try? fm.contentsOfDirectory(atPath: full)) == ["the-real-index"] &&
                            valid(full + "/the-real-index", directory: false)
                    }
                    return (file == "index" || file.wholeMatch(of: /[0-9a-f]{16}_[01]/) != nil) &&
                        valid(full, directory: false)
                }
            }
        }
        guard entries.contains("index") else { return false }
        return entries.allSatisfy {
            ($0 == "index" || $0.wholeMatch(of: /data_[0-3]|f_[0-9a-f]{6}/) != nil) &&
                valid(path + "/" + $0, directory: false)
        }
    }

    public enum Readiness: Sendable { case eligible, running, recentOrUnknown, unavailable }

    public static func readiness(_ item: Finding) -> Readiness {
        guard candidate(item), let id = owner(item.path),
              let identity = item.scannedIdentity, FileIdentity(path: item.path) == identity,
              NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil else { return .unavailable }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return .running }
        return stale(item.path, now: Date()) ? .eligible : .recentOrUnknown
    }

    static func allows(_ item: Finding, approvals: Set<String>, ignored: IgnoreListStore) -> Bool {
        guard approvals.contains(item.path), let paths = ignored.validatedPaths(),
              !ignored.isIgnored(item.path, ignoredPaths: paths),
              readiness(item) == .eligible, let id = owner(item.path) else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }
}
