import Foundation
import Darwin

public struct ProjectArtifactRecord: Identifiable, Codable, Sendable, Hashable {
    public var id: String { artifactPath }
    public let projectName: String
    public let projectPath: String
    public let artifactName: String
    public let scannedIdentity: FileIdentity?
    public let artifactPath: String
    public let ecosystem: String
    public let allocatedBytes: Int64
    public let inactiveDays: Int
    public let activeProcesses: [String]

    public let isProtected: Bool
    public let hasLockfile: Bool
    public let freshness: Freshness?

    /// Only build folders of projects that are clearly left alone. The rest is chosen one by one.
    public var allowsBulkSelection: Bool { !isProtected && freshness?.state == .outdated }

    public var isActive: Bool { !activeProcesses.isEmpty }

    public init(
        projectName: String,
        projectPath: String,
        artifactName: String,
        artifactPath: String,
        ecosystem: String,
        allocatedBytes: Int64,
        inactiveDays: Int,
        activeProcesses: [String] = [],
        isProtected: Bool = false,
        hasLockfile: Bool = false,
        freshness: Freshness? = nil
    ) {
        self.projectName = projectName
        self.projectPath = projectPath
        self.artifactName = artifactName
        self.scannedIdentity = FileIdentity(path: artifactPath)
        self.artifactPath = artifactPath
        self.ecosystem = ecosystem
        self.allocatedBytes = allocatedBytes
        self.inactiveDays = inactiveDays
        self.activeProcesses = activeProcesses
        self.isProtected = isProtected || !activeProcesses.isEmpty
        self.hasLockfile = hasLockfile
        self.freshness = freshness
    }
}

/// Discovers regenerable developer build folders (`node_modules`, Rust `target`, Python `.venv`,
/// Swift `.build`, Flutter `build`, `Pods`, `.next` and the like) inside user project directories, checking project inactivity
/// and live open file descriptors so active dev servers / IDEs are never disrupted.
public final class ProjectArtifactsScanner: Sendable {
    public static let category = "Сборочные артефакты проектов"

    public static let defaultRoots: [String] = [
        "Developer", "Projects", "Code", "Work", "Desktop", "Documents", "dev", "src", "repos", "git",
        "GitHub", "Sites", "workspace", "workspaces", "coding", "programming", "go/src",
        "AndroidStudioProjects", "IdeaProjects", "PycharmProjects", "WebstormProjects", "StudioProjects"
    ].map { "~/" + $0 }

    private struct ArtifactSignature: Sendable {
        let folderName: String
        let ecosystem: String
        let requiredSiblingMarkers: [String]
    }

    private static let signatures: [ArtifactSignature] = [
        ArtifactSignature(folderName: "node_modules", ecosystem: "Node.js", requiredSiblingMarkers: ["package.json"]),
        ArtifactSignature(folderName: ".next", ecosystem: "Next.js", requiredSiblingMarkers: ["package.json"]),
        ArtifactSignature(folderName: ".turbo", ecosystem: "Turborepo", requiredSiblingMarkers: ["package.json"]),
        ArtifactSignature(folderName: ".nuxt", ecosystem: "Nuxt", requiredSiblingMarkers: ["package.json"]),
        ArtifactSignature(folderName: "target", ecosystem: "Rust / Cargo", requiredSiblingMarkers: ["Cargo.toml"]),
        ArtifactSignature(folderName: ".venv", ecosystem: "Python", requiredSiblingMarkers: ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile"]),
        ArtifactSignature(folderName: "venv", ecosystem: "Python", requiredSiblingMarkers: ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile"]),
        ArtifactSignature(folderName: ".build", ecosystem: "SwiftPM", requiredSiblingMarkers: ["Package.swift"]),
        ArtifactSignature(folderName: "Pods", ecosystem: "CocoaPods", requiredSiblingMarkers: ["Podfile"]),
        ArtifactSignature(folderName: ".svelte-kit", ecosystem: "SvelteKit", requiredSiblingMarkers: ["package.json"]),
        ArtifactSignature(folderName: ".angular", ecosystem: "Angular", requiredSiblingMarkers: ["angular.json"]),
        ArtifactSignature(folderName: ".parcel-cache", ecosystem: "Parcel", requiredSiblingMarkers: ["package.json"]),
        ArtifactSignature(folderName: ".astro", ecosystem: "Astro", requiredSiblingMarkers: ["package.json"]),
        ArtifactSignature(folderName: ".output", ecosystem: "Nuxt / Nitro", requiredSiblingMarkers: ["nuxt.config.ts", "nuxt.config.js", "nitro.config.ts"]),
        ArtifactSignature(folderName: ".dart_tool", ecosystem: "Dart / Flutter", requiredSiblingMarkers: ["pubspec.yaml"]),
        ArtifactSignature(folderName: "build", ecosystem: "Flutter / Gradle",
                          requiredSiblingMarkers: ["pubspec.yaml", "build.gradle", "build.gradle.kts"]),
        ArtifactSignature(folderName: ".cxx", ecosystem: "Android NDK", requiredSiblingMarkers: ["build.gradle", "build.gradle.kts"]),
        ArtifactSignature(folderName: ".gradle", ecosystem: "Gradle", requiredSiblingMarkers: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]),
        ArtifactSignature(folderName: ".tox", ecosystem: "Python", requiredSiblingMarkers: ["tox.ini", "pyproject.toml", "setup.cfg"]),
        ArtifactSignature(folderName: ".mypy_cache", ecosystem: "Python", requiredSiblingMarkers: ["pyproject.toml", "mypy.ini", "setup.cfg", "requirements.txt"]),
        ArtifactSignature(folderName: ".ruff_cache", ecosystem: "Python", requiredSiblingMarkers: ["pyproject.toml", "ruff.toml", "requirements.txt"])
    ]

    private static let signatureByName: [String: ArtifactSignature] = Dictionary(
        uniqueKeysWithValues: signatures.map { ($0.folderName, $0) }
    )

    /// A folder with a known name next to the file of its tool, exactly as `scan` finds it.
    static func isArtifact(_ path: String) -> Bool {
        guard let signature = signatureByName[(path as NSString).lastPathComponent] else { return false }
        let project = (path as NSString).deletingLastPathComponent
        var st = stat()
        guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { return false }
        return signature.requiredSiblingMarkers.contains {
            lstat(project + "/" + $0, &st) == 0 && st.st_mode & S_IFMT == S_IFREG
        }
    }

    private static let skipDescentNames: Set<String> = [
        ".git", "Library", ".Trash", "node_modules", "target", ".venv", "venv", ".build", "Pods", ".next", ".turbo", ".nuxt",
        ".svelte-kit", ".angular", ".parcel-cache", ".astro", ".output", ".dart_tool", ".gradle", ".tox", ".mypy_cache", ".ruff_cache", ".cxx"
    ]

    public init() {}

    public func scan(
        roots: [String] = ProjectArtifactsScanner.defaultRoots,
        scanner: DiskScanner = DiskScanner(),
        openFiles: ContextEnricher.OpenFilesSnapshot? = nil,
        minBytes: Int64 = 20 * 1024 * 1024,
        maxDepth: Int = 12,
        token: ScanCancellationToken? = nil
    ) -> [ProjectArtifactRecord] {
        let fm = FileManager.default
        // `Code` and `code` are one folder on a case-insensitive disk, and a root can sit inside another.
        var seenFolders = Set<String>()
        func firstVisit(_ st: stat) -> Bool { seenFolders.insert("\(st.st_dev):\(st.st_ino)").inserted }
        let expandedRoots = roots.map { ($0 as NSString).expandingTildeInPath }.filter { fm.fileExists(atPath: $0) }

        struct Candidate: Sendable {
            let projectPath: String
            let artifactPath: String
            let signature: ArtifactSignature
            let locked: Bool
        }

        var candidates: [Candidate] = []

        for root in expandedRoots {
            var stack: [(String, Int)] = [(root, 0)]
            while let (dirPath, depth) = stack.popLast() {
                if token?.isCancelled == true { return [] }
                var folder = stat()
                guard stat(dirPath, &folder) == 0, firstVisit(folder) else { continue }
                guard let entries = autoreleasepool(invoking: { try? fm.contentsOfDirectory(atPath: dirPath) }) else { continue }
                let entrySet = Set(entries)

                for name in entries {
                    let childPath = dirPath + "/" + name
                    var st = stat()
                    guard lstat(childPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }

                    if let sig = Self.signatureByName[name] {
                        func regular(_ name: String) -> Bool {
                            var file = stat()
                            return entrySet.contains(name) && lstat(dirPath + "/" + name, &file) == 0 &&
                                file.st_mode & S_IFMT == S_IFREG
                        }
                        let hasMarker = sig.requiredSiblingMarkers.contains(where: regular)
                        // `build` is a common name: without a Flutter or Gradle project next to it, it is an ordinary folder.
                        if !hasMarker && name == "build" {
                            if depth < maxDepth { stack.append((childPath, depth + 1)) }
                            continue
                        }
                        if hasMarker {
                            let locks: [String]
                            switch name {
                            case ".venv", "venv", ".tox": locks = ["uv.lock", "poetry.lock", "Pipfile.lock"]
                            case "target": locks = ["Cargo.lock"]
                            case ".build": locks = ["Package.resolved"]
                            case "Pods": locks = ["Podfile.lock"]
                            case "build" where !regular("pubspec.yaml"): locks = sig.requiredSiblingMarkers
                            case ".dart_tool", "build": locks = ["pubspec.lock"]
                            // Caches of tools: nothing is downloaded again.
                            case ".gradle", ".cxx", ".mypy_cache", ".ruff_cache": locks = sig.requiredSiblingMarkers
                            default: locks = ["package-lock.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock", "bun.lockb"]
                            }
                            candidates.append(Candidate(projectPath: dirPath, artifactPath: childPath,
                                                        signature: sig, locked: locks.contains(where: regular)))
                        }
                        continue
                    }

                    if depth < maxDepth && !Self.skipDescentNames.contains(name) && !name.hasSuffix(".app") && !name.hasSuffix(".photoslibrary") {
                        stack.append((childPath, depth + 1))
                    }
                }
            }
        }

        let immutableCandidates = candidates
        // A module may be silent while the project around it is in daily work.
        let identities = Dictionary(uniqueKeysWithValues: Set(candidates.map(\.projectPath)).map {
            ($0, ProjectIdentity.locate($0) ?? ProjectIdentity(root: $0, mainCheckout: nil))
        })
        let roots = Set(identities.values.map(\.root)).sorted()
        let activity = Dictionary(uniqueKeysWithValues: zip(roots, ProjectRegistry.concurrentMap(roots) {
            token?.isCancelled == true ? Date() : ProjectRegistry.lastActivity($0)
        }))
        final class LockedArtifacts: @unchecked Sendable {
            private let lock = NSLock()
            var items: [ProjectArtifactRecord] = []
            func append(_ record: ProjectArtifactRecord) {
                lock.lock()
                items.append(record)
                lock.unlock()
            }
        }
        let collected = LockedArtifacts()

        DispatchQueue.concurrentPerform(iterations: immutableCandidates.count) { idx in
            let cand = immutableCandidates[idx]
            guard let measured = scanner.measurePath(cand.artifactPath, token: token),
                  measured.allocatedBytes >= minBytes else { return }

            let lastActivity = projectLastActivityDate(projectPath: cand.projectPath, fallback: measured.lastModified)
            let inactiveDays = max(0, Int(Date().timeIntervalSince(lastActivity) / 86_400))
            let procs = openFiles?.processesUsing(prefix: cand.projectPath) ?? []
            let identity = identities[cand.projectPath]
            let root = identity?.root ?? cand.projectPath
            let projName = (identity?.name ?? (cand.projectPath as NSString).lastPathComponent) + cand.projectPath.dropFirst(root.count)
            let now = Date()
            let freshness = Self.freshness(processes: procs, module: Freshness.days(since: lastActivity, now: now),
                project: Freshness.days(since: activity[root] ?? now, now: now),
                folder: Freshness.days(since: measured.newestChange ?? measured.lastModified, now: now))

            let record = ProjectArtifactRecord(
                projectName: projName,
                projectPath: cand.projectPath,
                artifactName: cand.signature.folderName,
                artifactPath: cand.artifactPath,
                ecosystem: cand.signature.ecosystem,
                allocatedBytes: measured.allocatedBytes,
                inactiveDays: inactiveDays,
                activeProcesses: procs,
                isProtected: measured.containsRepository || measured.inaccessibleCount > 0
                    || ContextEnricher.protectedByRepository(cand.artifactPath, isOldBuild: { freshness.state == .outdated }),
                hasLockfile: cand.locked,
                freshness: freshness
            )
            collected.append(record)
        }

        return collected.items.sorted { $0.allocatedBytes > $1.allocatedBytes }
    }

    /// A known build folder whose whole project has been left alone, by the same measure as in `scan`.
    static func isOldBuild(_ path: String) -> Bool {
        guard isArtifact(path), let node = DiskScanner().measurePath(path) else { return false }
        let module = (path as NSString).deletingLastPathComponent, now = Date()
        func days(_ date: Date) -> Int { Freshness.days(since: date, now: now) }
        return freshness(processes: [],
                         module: days(ProjectArtifactsScanner().projectLastActivityDate(projectPath: module, fallback: node.lastModified)),
                         project: days(ProjectRegistry.lastActivity(ProjectIdentity.locate(module)?.root ?? module)),
                         folder: days(node.newestChange ?? node.lastModified)).state == .outdated
    }

    static func freshness(processes: [String], module: Int, project: Int, folder: Int) -> Freshness {
        if !processes.isEmpty { return Freshness(.current, "Проект сейчас открыт.") }
        let days = min(module, folder)
        if days < Freshness.recentDays { return Freshness(.current, "Проектом пользовались за последние две недели.") }
        if project < Freshness.recentDays { return Freshness(.unsure, "Эта часть не менялась \(days) дн., но сам проект в работе.") }
        return Freshness(min(days, project) >= Freshness.oldDays ? .outdated : .unsure, "Проект не менялся \(min(days, project)) дн.")
    }

    public func buildRemovalFinding(for record: ProjectArtifactRecord) -> Finding {
        let risk: RiskLevel = record.isProtected ? .personal : .review
        var warnings: [String] = record.hasLockfile ? [] : ["Не найден файл фиксации версий зависимостей."]
        if record.isActive {
            warnings.append("Проект используется процессами: \(record.activeProcesses.joined(separator: ", "))")
        }
        return Finding(
            path: record.artifactPath,
            displayName: "\(record.projectName)/\(record.artifactName) (\(record.ecosystem))",
            category: Self.category,
            estimatedBytes: record.allocatedBytes,
            risk: risk,
            source: .deterministicRule,
            explanation: "Папка сборки \(record.ecosystem); оценка простоя по метаданным \(record.inactiveDays) дн.",
            consequence: "Проверьте локальные изменения и доступность зависимостей перед повторной сборкой.",
            action: .moveToTrash,
            context: EnrichmentContext(openByProcesses: record.activeProcesses),
            warnings: warnings,
            isSelected: false
        ).matchingSnapshot(record.scannedIdentity)
    }

    /// Newest change anywhere in the project, build folders aside. An edit deep in the tree counts too.
    /// A project too large to walk is treated as active, so it is never called inactive by mistake.
    func projectLastActivityDate(projectPath: String, fallback: Date, limit: Int = 20_000) -> Date {
        var newest = Int(fallback.timeIntervalSince1970)
        var st = stat()
        for name in ["index", "HEAD"] where lstat(projectPath + "/.git/" + name, &st) == 0 {
            newest = max(newest, st.st_mtimespec.tv_sec)
        }
        var stack = [projectPath]
        var seen = 0
        while let folder = stack.popLast() {
            let names = autoreleasepool { (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] }
            for name in names where name != ".DS_Store" && !Self.skipDescentNames.contains(name) {
                seen += 1
                guard seen <= limit else { return Date() }
                let path = folder + "/" + name
                guard lstat(path, &st) == 0 else { continue }
                if st.st_mode & S_IFMT == S_IFDIR { stack.append(path) } else { newest = max(newest, st.st_mtimespec.tv_sec) }
            }
        }
        return Date(timeIntervalSince1970: TimeInterval(newest))
    }
}
