import AppKit
import Foundation

/// Per-application GPU caches in the Darwin user cache directory. The system owns the format,
/// so every entry must match it exactly. Anything unknown keeps the whole folder out of the list.
enum MetalShaderCache {
    static let leaves = ["com.apple.metal", "com.apple.metalfe"]
    /// The *.list index is touched on every use, so its age is the last launch of the owner.
    static let staleAfter: TimeInterval = 14 * 86400

    static func discover(root: String? = CacheCatalog.userCacheDirectory(), now: Date = Date(),
                         running: (String) -> Bool = isRunning) -> [(CleanupRule, String)] {
        guard let root, let owners = try? FileManager.default.contentsOfDirectory(atPath: root) else { return [] }
        var result = [(CleanupRule, String)]()
        for owner in owners where thirdParty(owner) {
            for leaf in leaves {
                let path = root + "/" + owner + "/" + leaf
                guard CacheCatalog.isDirectory(path), let used = lastUse(path) else { continue }
                let busy = running(owner)
                let stale = !busy && now.timeIntervalSince(used) > staleAfter
                let name = title(owner)
                result.append((CleanupRule(
                    id: "metal." + owner + "." + leaf, relativePath: "metal/" + owner + "/" + leaf,
                    displayName: name + (leaf == "com.apple.metal" ? " · кэш графики" : " · модули Metal"),
                    category: "Кэши видеокарты", risk: stale ? .safe : .review,
                    explanation: "Подготовленная графика (шейдеры). Сохранения, настройки и файлы программы хранятся отдельно.",
                    consequence: busy ? "Программа запущена. Закройте её перед очисткой."
                        : "При следующем запуске программа подготовит графику заново. Игра может загружаться дольше.",
                    minBytes: 2 * 1024 * 1024), path))
            }
        }
        return result
    }

    static func owner(of path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard let leaf = parts.last, leaves.contains(leaf), parts.count > 2 else { return nil }
        return parts[parts.count - 2]
    }

    /// Repeated immediately before the move. The path must still be a leaf of this user's cache directory.
    static func ready(_ path: String, root: String? = CacheCatalog.userCacheDirectory(),
                      running: (String) -> Bool = isRunning) -> Bool {
        guard let root, let owner = owner(of: path), thirdParty(owner),
              leaves.contains(where: { path == root + "/" + owner + "/" + $0 }) else { return false }
        return !running(owner) && lastUse(path) != nil
    }

    static func thirdParty(_ owner: String) -> Bool {
        let key = owner.lowercased()
        return key.wholeMatch(of: /[a-z0-9][a-z0-9-]*(\.[a-z0-9_-]+)+/) != nil
            && !key.hasPrefix("com.apple.") && !key.hasPrefix("com.clicla.")
    }

    /// nil means the folder does not match the known layout.
    static func lastUse(_ path: String) -> Date? {
        var root = stat()
        guard CacheCatalog.isDirectory(path), lstat(path, &root) == 0, root.st_uid == getuid(),
              let entries = try? FileManager.default.contentsOfDirectory(atPath: path) else { return nil }
        let shaders = path.hasSuffix("/com.apple.metal")
        var newest: Int?
        func file(_ name: String) -> Bool {
            var st = stat()
            guard lstat(name, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_uid == getuid(),
                  st.st_nlink == 1, st.st_dev == root.st_dev else { return false }
            newest = max(newest ?? 0, st.st_mtimespec.tv_sec)
            return true
        }
        for entry in entries {
            let full = path + "/" + entry
            if !shaders && entry == "modules.timestamp" {
                guard file(full) else { return nil }
                continue
            }
            let known = shaders ? entry.wholeMatch(of: /[0-9]+(_[0-9]+)?/) != nil
                                : entry.wholeMatch(of: /[0-9A-Z]{8,16}/) != nil
            var st = stat()
            guard known, CacheCatalog.isDirectory(full), lstat(full, &st) == 0, st.st_dev == root.st_dev,
                  let names = try? FileManager.default.contentsOfDirectory(atPath: full) else { return nil }
            for name in names {
                let valid = shaders ? name.wholeMatch(of: /(functions|libraries)[0-9]*\.(data|list)/) != nil
                                    : name == "modules.idx" || name.wholeMatch(of: /[A-Za-z0-9_-]+\.pcm/) != nil
                guard valid, file(full + "/" + name) else { return nil }
            }
        }
        return newest.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    /// Helpers keep a cache of their own: "com.example.app.helper" belongs to "com.example.app".
    static func isRunning(_ owner: String) -> Bool {
        let key = owner.lowercased()
        return NSWorkspace.shared.runningApplications.contains { app in
            guard let id = app.bundleIdentifier?.lowercased() else { return false }
            return key == id || key.hasPrefix(id + ".") || id.hasPrefix(key + ".")
        }
    }

    static func title(_ owner: String) -> String {
        var parts = owner.split(separator: ".").map(String.init)
        while parts.count >= 2 {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: parts.joined(separator: ".")) {
                return url.deletingPathExtension().lastPathComponent
            }
            guard parts.count > 3 else { break }
            parts.removeLast()
        }
        let generic: Set<String> = ["helper", "gpu", "app", "client", "gameclient"]
        let last = owner.split(separator: ".").map(String.init).last { !generic.contains($0.lowercased()) } ?? owner
        return last.replacingOccurrences(of: "-", with: " ")
    }
}
