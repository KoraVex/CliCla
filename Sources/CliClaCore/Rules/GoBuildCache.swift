import Foundation
import CryptoKit

/// Private Go build caches embedded in versioned toolchains. Never target source, modules or the toolchain.
enum GoBuildCache {
    static func discover(home: String) -> [CleanupRule] {
        let base = home + "/Library/Caches"
        guard CacheCatalog.isDirectory(base), let apps = try? FileManager.default.contentsOfDirectory(atPath: base) else { return [] }
        var result = [CleanupRule]()
        for app in apps where app.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,99}/) != nil {
            let tools = base + "/" + app + "/build-tools"
            guard CacheCatalog.isDirectory(tools), let builds = try? FileManager.default.contentsOfDirectory(atPath: tools) else { continue }
            for build in builds where build.wholeMatch(of: /(arm64|x86_64)-[0-9a-f]{16}/) != nil {
                let relative = "Library/Caches/\(app)/build-tools/\(build)/gocache"
                guard CacheCatalog.isDirectory(home + "/" + relative) else { continue }
                result.append(CleanupRule(id: "go.embedded." + relative, relativePath: relative,
                    displayName: app + " · Go · " + String(build.suffix(6)), category: "Кэши сборки",
                    risk: .review, explanation: "Кэш компиляции Go. Исходники, модули и компилятор остаются на месте.",
                    consequence: "Завершите сборки. Следующая компиляция займёт больше времени.", minBytes: 1024 * 1024))
            }
        }
        return result
    }

    static func valid(_ root: String) -> Bool {
        var info = stat()
        guard CacheCatalog.isDirectory(root), lstat(root, &info) == 0, info.st_uid == getuid(),
              let entries = try? FileManager.default.contentsOfDirectory(atPath: root), entries.count == (entries.contains("README") ? 258 : 257),
              entries.contains("trim.txt") else { return false }
        func regular(_ path: String) -> Bool {
            var st = stat()
            return lstat(path, &st) == 0 && st.st_dev == info.st_dev && st.st_uid == getuid() &&
                st.st_mode & S_IFMT == S_IFREG && st.st_nlink == 1 && st.st_flags & UInt32(SF_DATALESS) == 0
        }
        func metadata(_ name: String) -> Data? {
            let path = root + "/" + name
            guard regular(path) else { return nil }
            let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
            guard fd >= 0 else { return nil }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? file.close() }
            var st = stat()
            guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= 256,
                  st.st_nlink == 1, st.st_uid == getuid(), st.st_flags & UInt32(SF_DATALESS) == 0,
                  let data = try? file.read(upToCount: 257), data.count == st.st_size else { return nil }
            return data
        }
        guard let trim = metadata("trim.txt"), (1...12).contains(trim.count),
              trim.allSatisfy({ (48...57).contains($0) }) else { return false }
        // Only the exact cmd/go cacheREADME. A user-authored README blocks cleanup.
        if entries.contains("README") {
            guard let data = metadata("README"),
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() ==
                    "a3262e677c9d569d3fa9da7a2255f4584dc7e81409952ce924e9073a1df48fc7" else { return false }
        }
        var count = 0
        for bucket in entries where bucket != "trim.txt" && bucket != "README" {
            let dir = root + "/" + bucket
            var st = stat()
            guard bucket.wholeMatch(of: /[0-9a-f]{2}/) != nil, lstat(dir, &st) == 0,
                  st.st_dev == info.st_dev, st.st_uid == getuid(), CacheCatalog.isDirectory(dir),
                  let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return false }
            for name in names {
                guard name.hasPrefix(bucket), name.wholeMatch(of: /[0-9a-f]{64}-[ad]/) != nil,
                      regular(dir + "/" + name) else { return false }
                count += 1
            }
        }
        return count > 0
    }
}
