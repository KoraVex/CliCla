import Darwin
import Foundation

/// Pin the parent and traverse descendants relative to open directory descriptors.
enum DirectUnlink {
    static func check(_ path: String, expected: FileIdentity) -> (Bool, String?) {
        walk(path, expected: expected, removing: false)
    }

    static func remove(_ path: String, expected: FileIdentity) -> (Bool, String?) {
        walk(path, expected: expected, removing: true)
    }

    private static func walk(_ path: String, expected: FileIdentity, removing: Bool) -> (Bool, String?) {
        var parts = path.split(separator: "/").map(String.init)
        guard path.hasPrefix("/"), !path.utf8.contains(0), !parts.contains("."), !parts.contains(".."),
              let name = parts.popLast() else { return (false, "Недопустимый путь.") }
        // Darwin aliases these system directories to /private. Never follow user links.
        if let first = parts.first, ["var", "tmp", "etc"].contains(first) { parts.insert("private", at: 0) }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var parent = open("/", flags)
        guard parent >= 0 else { return (false, String(cString: strerror(errno))) }
        defer { close(parent) }
        for component in parts {
            let next = openat(parent, component, flags)
            guard next >= 0 else { return (false, String(cString: strerror(errno))) }
            close(parent)
            parent = next
        }
        do {
            try visit(name, in: parent, device: nil, expected: expected, removing: removing)
            return (true, nil)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private static func visit(_ name: String, in parent: Int32, device: dev_t?,
                              expected: FileIdentity? = nil, removing: Bool) throws {
        // An empty `.git` file is a marker left by package managers, not a checkout.
        guard name.lowercased() != ".git" || DiskScanner.isEmptyFile(name, in: parent) else { throw POSIXError(.EPERM) }
        func failure() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var st = stat()
        guard fstatat(parent, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { throw failure() }
        if let expected, FileIdentity(st) != expected { throw POSIXError(.ESTALE) }
        guard device == nil || device == st.st_dev else { throw POSIXError(.EXDEV) }
        let directory = (st.st_mode & S_IFMT) == S_IFDIR
        let immutable = st.st_flags & UInt32(UF_IMMUTABLE) != 0
        if directory || (immutable && st.st_mode & S_IFMT == S_IFREG && st.st_nlink == 1) {
            let flags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK
            let fd = openat(parent, name, directory ? flags | O_DIRECTORY : flags)
            guard fd >= 0 else { throw failure() }
            defer { close(fd) }
            var actual = stat()
            guard fstat(fd, &actual) == 0, actual.st_dev == st.st_dev, actual.st_ino == st.st_ino else {
                throw POSIXError(.ESTALE)
            }
            if removing && immutable && fchflags(fd, st.st_flags & ~UInt32(UF_IMMUTABLE)) != 0 { throw failure() }
            if directory {
                if removing && st.st_mode & S_IWUSR == 0 && fchmod(fd, st.st_mode | S_IWUSR) != 0 { throw failure() }
                let copy = dup(fd)
                guard copy >= 0 else { throw failure() }
                guard let dir = fdopendir(copy) else { close(copy); throw failure() }
                defer { closedir(dir) }
                var children: [String] = []
                while true {
                    errno = 0
                    guard let entry = readdir(dir) else {
                        if errno != 0 { throw failure() }
                        break
                    }
                    let child = withUnsafeBytes(of: entry.pointee.d_name) {
                        String(validatingCString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
                    }
                    guard let child else { throw POSIXError(.EILSEQ) }
                    if child != "." && child != ".." { children.append(child) }
                }
                for child in children { try visit(child, in: fd, device: st.st_dev, removing: removing) }
            }
        }
        guard removing else { return }
        var current = stat()
        guard fstatat(parent, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
              current.st_dev == st.st_dev, current.st_ino == st.st_ino else { throw POSIXError(.ESTALE) }
        guard unlinkat(parent, name, directory ? AT_REMOVEDIR : 0) == 0 else { throw failure() }
    }
}
