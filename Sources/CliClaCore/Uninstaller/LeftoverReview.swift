import AppKit
import Foundation

/// A missing owner is only evidence for human review, never a cleanup instruction.
public struct LeftoverReview: Identifiable, Sendable {
    public let id: String
    public let entries: [ScannedNode]
    public var includesHTTPState: Bool { entries.contains { $0.path.contains("/Library/HTTPStorages/") } }
    public var bytes: Int64 { entries.reduce(0) { $0 + $1.allocatedBytes } }

    public static func discover(ignore: IgnoreListStore) -> [Self]? {
        let home = NSHomeDirectory()
        let open = ContextEnricher().snapshotOpenFiles()
        guard !open.openPaths.isEmpty, let paths = ignore.validatedPaths() else { return nil }
        var identifiers = Set<String>()
        for directory in ["/Applications", home + "/Applications", "/System/Applications"] {
            if directory.hasPrefix(home), !FileManager.default.fileExists(atPath: directory) { continue }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return nil }
            for app in names where app.lowercased().hasSuffix(".app") {
                if let id = Bundle(path: directory + "/" + app)?.bundleIdentifier { identifiers.insert(id.lowercased()) }
            }
        }
        let receipts = ShellRunner.run(executable: "/usr/sbin/pkgutil", arguments: ["--pkgs"], timeoutSeconds: 5)
        guard receipts.exitCode == 0 else { return nil }
        identifiers.formUnion(receipts.stdout.split(separator: "\n").map { $0.lowercased() })
        return scan(home: home, now: Date(), installed: identifiers, open: open,
                    ignored: { ignore.isIgnored($0, ignoredPaths: paths) },
                    registered: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil ||
                        !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty })
    }

    // Metadata only. Never open the SQLite database or infer that it is disposable.
    private static func oldHTTPState(_ path: String, now: Date) -> Bool {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: path),
              files.contains("httpstorages.sqlite"),
              Set(files).isSubset(of: ["httpstorages.sqlite", "httpstorages.sqlite-shm", "httpstorages.sqlite-wal"])
        else { return false }
        return files.allSatisfy { name in
            var st = stat()
            return lstat(path + "/" + name, &st) == 0 && st.st_mode & S_IFMT == S_IFREG &&
                st.st_nlink == 1 && st.st_uid == getuid() &&
                Double(max(st.st_ctimespec.tv_sec, st.st_mtimespec.tv_sec)) < now.timeIntervalSince1970 - 30 * 86400
        }
    }

    static func scan(home: String, now: Date, installed: Set<String>, open: ContextEnricher.OpenFilesSnapshot,
                     ignored: (String) -> Bool, registered: (String) -> Bool) -> [Self]? {
        guard !open.openPaths.isEmpty else { return nil }
        let scanner = DiskScanner()
        var groups = [String: [ScannedNode]]()
        var rejected = Set<String>()
        for base in ["Caches", "Logs", "HTTPStorages"] {
            let root = home + "/Library/" + base
            var meta = stat()
            if lstat(root, &meta) != 0 && errno == ENOENT { continue }
            guard CacheCatalog.isDirectory(root),
                  let names = try? FileManager.default.contentsOfDirectory(atPath: root) else { return nil }
            for name in names {
                if Task.isCancelled { return nil }
                let key = name.lowercased()
                let path = root + "/" + name
                guard key.wholeMatch(of: /[a-z][a-z0-9-]*(\.[a-z0-9_-]+){2,}/) != nil,
                      !key.hasPrefix("com.apple."), !key.hasPrefix("com.clicla."),
                      !["shipit", "updater", "update", "helper", "sparkle", "agent"].contains(where: key.contains),
                      !rejected.contains(key), !ignored(path), CacheCatalog.isDirectory(path) else { continue }
                if installed.contains(where: { key == $0 || key.hasPrefix($0 + ".") || $0.hasPrefix(key + ".") }) ||
                    registered(name) || !open.processesUsing(prefix: path).isEmpty {
                    rejected.insert(key)
                    continue
                }
                let http = base == "HTTPStorages"
                if http && !oldHTTPState(path, now: now) { continue }
                var st = stat()
                guard lstat(path, &st) == 0, st.st_uid == getuid(),
                      Double(max(st.st_mtimespec.tv_sec, st.st_ctimespec.tv_sec)) < now.timeIntervalSince1970 - 30 * 86400,
                      let node = scanner.measurePath(path), node.allocatedBytes > 0,
                      node.inaccessibleCount == 0, (http || !node.containsPrivateState), !node.containsRepository,
                      let identity = node.scannedIdentity, FileIdentity(path: path) == identity else { continue }
                groups[name, default: []].append(node)
            }
        }
        return groups.compactMap { rejected.contains($0.key.lowercased()) ? nil : Self(id: $0.key, entries: $0.value) }
            .sorted { $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes }
    }
}
