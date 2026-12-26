import Foundation

/// Gives every reviewable finding a freshness verdict and singles out old versions inside folders that stay.
struct FreshnessReview {
    let registry: ProjectRegistry
    let scanner: DiskScanner
    var openFiles = ContextEnricher.OpenFilesSnapshot(openPaths: [])
    var home = NSHomeDirectory()
    var now = Date()
    var minBytes: Int64 = 10 * 1024 * 1024
    var token: ScanCancellationToken?

    func apply(to findings: [Finding], changed: [String: Date]) -> [Finding] {
        var result: [Finding] = []
        for var item in findings {
            guard item.risk == .review, !item.isBlockedBySafety, item.action == .moveToTrash else { result.append(item); continue }
            let folder = (item.path as NSString).deletingLastPathComponent
            let siblings = VersionFamilies(entries(folder))
            let name = (item.path as NSString).lastPathComponent
            if let newer = siblings.older[name] {
                item.freshness = superseded(item.path, by: newer, changed: changed[item.path])
            } else if siblings.newest.contains(name) {
                item.freshness = Freshness(.current, "Самая новая версия из лежащих рядом.")
            } else if item.freshness == nil {
                item.freshness = (changed[item.path] ?? newestChange(item.path)).map { .byAge($0, now: now) }
                    ?? Freshness(.unsure, "Нет признаков, по которым можно судить.")
            }
            result.append(item)
            if item.freshness?.state != .outdated { result += oldParts(of: item) }
        }
        let known = Set(result.map(\.path))
        result += oldReleases().filter { !known.contains($0.path) }
        return checkMentions(result)
    }

    /// An older file is replaced by the newer one, unless it was made later. Folders of several versions
    /// may each serve their own project, so only long silence counts there.
    private func superseded(_ path: String, by newer: VersionFamilies.Newer, changed: Date?) -> Freshness {
        guard CacheCatalog.isDirectory(path) else {
            let newest = (path as NSString).deletingLastPathComponent + "/" + newer.name
            guard let own = modified(path), let other = modified(newest), own <= other else {
                return Freshness(.unsure, "Рядом есть версия \(newer.label), но этот файл появился позже.")
            }
            return Freshness(.outdated, "Рядом есть версия \(newer.label).")
        }
        if let changed, Freshness.days(since: changed, now: now) >= Freshness.oldDays {
            return Freshness(.outdated, "Рядом есть версия \(newer.label).")
        }
        return Freshness(.unsure, "Рядом есть версия \(newer.label), но эта может быть нужна другому проекту.")
    }

    /// The date of a single file says when it was made, not whether it is used.
    private func newestChange(_ path: String) -> Date? {
        guard CacheCatalog.isDirectory(path), let node = scanner.measurePath(path, token: token) else { return nil }
        return node.newestChange ?? node.lastModified
    }

    private func modified(_ path: String) -> Int? {
        var st = stat()
        return lstat(path, &st) == 0 ? st.st_mtimespec.tv_sec : nil
    }

    // MARK: Old versions inside a folder

    private func oldParts(of folder: Finding) -> [Finding] {
        guard CacheCatalog.isDirectory(folder.path) else { return [] }
        if folder.path == home + "/.gradle/caches" || folder.path == home + "/.gradle/wrapper/dists" { return gradle(folder) }
        guard folder.category == "Временные файлы" || isPlainCache(folder.path) else { return [] }
        let nested = entries(folder.path).filter(\.isDirectory).prefix(200).map { folder.path + "/" + $0.name }
        return ([folder.path] + nested).flatMap { parent -> [Finding] in
            let items = entries(parent)
            let found = VersionFamilies(items)
            let older = items.compactMap { item in
                found.older[item.name].flatMap { newer -> Finding? in
                    let path = parent + "/" + item.name
                    guard let node = scanner.measurePath(path, token: token) else { return nil }
                    return part(path, of: folder, node: node,
                                superseded(path, by: newer, changed: node.newestChange ?? node.lastModified))
                }
            }
            return older + repeatedDownloads(items, in: parent, of: folder)
        }
    }

    /// `<hash>-tool.zip` twice: probably an earlier download of the same file, but the names do not prove it.
    private func repeatedDownloads(_ items: [(name: String, isDirectory: Bool)], in parent: String, of folder: Finding) -> [Finding] {
        let hashed = items.compactMap { item -> (name: String, plain: String, date: Int)? in
            var st = stat()
            guard !item.isDirectory, let match = item.name.prefixMatch(of: /[0-9a-f]{12,64}[-_]/),
                  lstat(parent + "/" + item.name, &st) == 0 else { return nil }
            return (item.name, String(item.name[match.range.upperBound...]), st.st_mtimespec.tv_sec)
        }
        return Dictionary(grouping: hashed, by: \.plain).values.filter { (2...4).contains($0.count) }.flatMap { group in
            group.sorted { $0.date > $1.date }.dropFirst().compactMap {
                part(parent + "/" + $0.name, of: folder, Freshness(.unsure, "Рядом есть более поздний файл с тем же именем."))
            }
        }
    }

    /// Gradle keeps a folder per version. The wrapper file of a project says which one it needs.
    private func gradle(_ folder: Finding) -> [Finding] {
        guard !registry.gradleVersions.isEmpty || !registry.worktreeGradleVersions.isEmpty else { return [] }
        return entries(folder.path).filter(\.isDirectory).compactMap { item in
            guard let match = item.name.wholeMatch(of: /(?:gradle-)?([0-9]+(?:\.[0-9]+)+)(?:-bin|-all)?/),
                  !registry.gradleVersions.contains(String(match.1)) else { return nil }
            let path = folder.path + "/" + item.name
            guard let node = scanner.measurePath(path, token: token) else { return nil }
            if registry.worktreeGradleVersions.contains(String(match.1)) {
                return part(path, of: folder, node: node,
                            Freshness(.unsure, "Gradle \(String(match.1)) нужен только рабочим копиям Git, но не основным проектам."))
            }
            let recent = Freshness.days(since: node.newestChange ?? node.lastModified, now: now) < Freshness.recentDays
            return part(path, of: folder, node: node, recent
                ? Freshness(.unsure, "Найденным проектам Gradle \(String(match.1)) не нужен, но папка недавно менялась.")
                : Freshness(.outdated, "Ни один найденный проект не использует Gradle \(String(match.1))."))
        }
    }

    private func part(_ path: String, of folder: Finding, node known: ScannedNode? = nil, _ freshness: Freshness) -> Finding? {
        guard token?.isCancelled != true, let node = known ?? scanner.measurePath(path, token: token),
              node.allocatedBytes >= minBytes,
              ContentPolicy.refusal(node, source: .deterministicRule, home: home) == nil else { return nil }
        var item = Finding(
            path: path, displayName: folder.displayName + " · " + node.name, category: folder.category,
            estimatedBytes: node.allocatedBytes, isApproximateSize: node.hasHardlinksDeduplicated, risk: .review,
            source: .deterministicRule, explanation: "Отдельная версия внутри папки, остальное содержимое не затрагивается.",
            consequence: folder.consequence, action: .moveToTrash, context: EnrichmentContext(openByProcesses: openFiles.processesUsing(prefix: path))
        ).matchingSnapshot(node.scannedIdentity)
        item.freshness = freshness
        return item
    }

    // MARK: Old releases of projects

    private static let outputs = ["dist", "build", "release", "releases", "out", "artifacts"]
    private static let packages: Set<String> = ["zip", "dmg", "pkg", "apk", "aab", "ipa", "tar", "gz", "tgz", "xz", "whl", "exe", "msi", "deb", "vsix"]

    private func oldReleases() -> [Finding] {
        let repositories = RepositoryMemo()
        return registry.entries.flatMap { entry -> [Finding] in
            Set([entry.project.root] + entry.folders).sorted().flatMap { base in Self.outputs.map { base + "/" + $0 } }.flatMap { folder -> [Finding] in
                let files = entries(folder).filter { !$0.isDirectory && Self.packages.contains(($0.name as NSString).pathExtension.lowercased()) }
                return VersionFamilies(files).older.sorted { $0.key < $1.key }.compactMap { name, newer in
                    let path = folder + "/" + name
                    guard let node = scanner.measurePath(path, token: token), node.allocatedBytes >= minBytes else { return nil }
                    let closed = ContextEnricher.protectedByRepository(path, memo: repositories)
                    var item = Finding(
                        path: path, displayName: entry.project.name + " · " + name, category: "Старые выпуски проектов",
                        estimatedBytes: node.allocatedBytes, risk: closed ? .personal : .review, source: .deterministicRule,
                        explanation: closed ? "Файл хранится в Git, или в проекте есть неопубликованные изменения." : "Собранный пакет прежней версии проекта.",
                        consequence: "Для возврата к этой версии пакет придётся собрать заново.",
                        action: .moveToTrash, context: EnrichmentContext(openByProcesses: openFiles.processesUsing(prefix: path)),
                        isBlockedBySafety: closed).matchingSnapshot(node.scannedIdentity)
                    // The only copy of a release may be wanted for a rollback, and files cannot tell.
                    item.freshness = Freshness(.unsure, "Рядом есть версия \(newer.label), но прежний выпуск может понадобиться для отката.")
                    return item
                }
            }
        }
    }

    // MARK: Mentions

    /// A project that names the file still counts on it. An unfinished search proves nothing, so doubt wins.
    private func checkMentions(_ findings: [Finding]) -> [Finding] {
        func isOpen(_ item: Finding) -> Bool { item.freshness.map { $0.state != .current } ?? false && item.risk == .review }
        let tokens = Dictionary(findings.filter(isOpen).compactMap { item in Self.token(item.path).map { (item.path, $0) } },
                                uniquingKeysWith: { first, _ in first })
        let mentions = registry.mentions(of: Set(tokens.values), token: token)
        return findings.map { raw in
            var item = raw
            guard isOpen(item), let state = item.freshness?.state, let text = tokens[item.path] else { return item }
            guard let mentions else {
                if state == .outdated { item.freshness = Freshness(.unsure, "Не удалось проверить, нужен ли файл проектам.") }
                return item
            }
            let live = (mentions[text] ?? []).filter { Freshness.days(since: $0.lastActivity, now: now) < Freshness.oldDays }
            guard let project = live.max(by: { $0.lastActivity < $1.lastActivity })?.project else { return item }
            item.freshness = state == .outdated
                ? Freshness(.unsure, "Похоже на старое, но упоминается в проекте \(project.name).")
                : Freshness(.current, "Упоминается в проекте \(project.name).")
            return item
        }
    }

    /// A telling name is searched as is. A plain folder name needs its parent, otherwise any word would match.
    static func token(_ path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        guard !name.contains("\n") else { return nil }
        let telling = name.count >= 8 && (VersionedName(name) != nil || !(name as NSString).pathExtension.isEmpty)
        let text = telling ? name : ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent + "/" + name
        return text.count >= 8 ? text : nil
    }

    // MARK: Files

    private func isPlainCache(_ path: String) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        return parent == home + "/Library/Caches" || parent == home + "/.cache"
    }

    private func entries(_ folder: String) -> [(name: String, isDirectory: Bool)] {
        guard CacheCatalog.isDirectory(folder), let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return [] }
        return names.sorted().compactMap { name in
            var st = stat()
            guard lstat(folder + "/" + name, &st) == 0 else { return nil }
            let kind = st.st_mode & S_IFMT
            return kind == S_IFDIR || kind == S_IFREG ? (name, kind == S_IFDIR) : nil
        }
    }
}
