import Foundation

/// Decides whether what lies inside a folder allows its removal. Git, open files and the stop list are checked elsewhere.
enum ContentPolicy {
    static let derivedData = "Library/Developer/Xcode/DerivedData"

    /// The reason to refuse, nil when the contents are fine.
    static func refusal(_ node: ScannedNode, source: ClassificationSource, home: String) -> String? {
        let unclear = "Повторная проверка не подтвердила безопасность содержимого."
        guard !node.containsRepository, node.inaccessibleCount == 0 else { return unclear }
        // Dependencies and build tools bring their own databases and test certificates.
        if ProjectArtifactsScanner.isArtifact(node.path) { return nil }
        if source == .userChoice {
            if node.containsSecrets { return "Внутри есть ключи, пароли или резервные копии. Удалите объект в Finder, если уверены." }
            let library = home + "/Library/"
            if node.containsPrivateState, node.path.lowercased().hasPrefix(library.lowercased()), !isVirtualMachine(node.path) {
                return "Внутри есть данные программы. Удалите их через саму программу или раздел «Удаление программ»."
            }
            return nil
        }
        if node.containsSecrets { return unclear }
        return node.containsPrivateState && !isXcodeBuild(node.path, home: home)
            && !isPackageCache(node.path, home: home) ? unclear : nil
    }

    /// Package names such as `androidx.sqlite` look like databases, and the tools index their caches in real ones.
    /// Both the exact place and the tag written by the tool are required. Keys and repositories still refuse.
    static func isPackageCache(_ path: String, home: String) -> Bool {
        guard [".gradle/caches", ".cache/uv", "Library/Caches/uv"].contains(where: { home + "/" + $0 == path }),
              CacheCatalog.isDirectory(path) else { return false }
        let tag = path + "/CACHEDIR.TAG"
        var st = stat()
        guard lstat(tag, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size < 4096,
              let data = FileManager.default.contents(atPath: tag) else { return false }
        return data.starts(with: Data("Signature: 8a477f597d28d172789f06886806bc55".utf8))
    }

    /// Xcode keeps the state of a build in `build.db` and the index in `data.mdb`.
    static func isXcodeBuild(_ path: String, home: String) -> Bool {
        let root = home + "/" + derivedData
        return path == root || path.hasPrefix(root + "/")
    }

    private static func isVirtualMachine(_ path: String) -> Bool {
        ["utm", "pvm", "vmwarevm"].contains((path as NSString).pathExtension.lowercased())
    }

    /// Packages checked out by Xcode are Git repositories and stay. Everything built next to them can go.
    static func xcodeBuildFolders(home: String) -> [String] {
        func children(_ path: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: home + "/" + path)) ?? []).sorted()
                .map { path + "/" + $0 }.filter { CacheCatalog.isDirectory(home + "/" + $0) }
        }
        return children(derivedData).flatMap { project in
            project.hasSuffix(".noindex") ? [project] : children(project).filter {
                ["Build", "Index", "Index.noindex", "Logs"].contains(($0 as NSString).lastPathComponent)
            }
        }
    }
}
