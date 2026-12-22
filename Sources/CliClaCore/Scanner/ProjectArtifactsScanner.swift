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
        hasLockfile: Bool = false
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
    }
}

/// Discovers regenerable developer build folders (`node_modules`, Rust `target`, Python `.venv`/`venv`,
/// Swift `.build`, `Pods`, `.next`, `.turbo`) inside user project directories, checking project inactivity
/// and live open file descriptors so active dev servers / IDEs are never disrupted.
public final class ProjectArtifactsScanner: Sendable {
    public static let defaultRoots: [String] = [
        "~/Developer",
        "~/Projects",
        "~/Code",
        "~/Work",
        "~/Desktop",
        "~/Documents"
    ]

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
        ArtifactSignature(folderName: "Pods", ecosystem: "CocoaPods", requiredSiblingMarkers: ["Podfile"])
    ]

    private static let signatureByName: [String: ArtifactSignature] = Dictionary(
        uniqueKeysWithValues: signatures.map { ($0.folderName, $0) }
    )

    private static let skipDescentNames: Set<String> = [
        ".git", "Library", ".Trash", "node_modules", "target", ".venv", "venv", ".build", "Pods", ".next", ".turbo", ".nuxt"
    ]

    public init() {}

    public func scan(
        roots: [String] = ProjectArtifactsScanner.defaultRoots,
        scanner: DiskScanner = DiskScanner(),
        openFiles: ContextEnricher.OpenFilesSnapshot? = nil,
        minBytes: Int64 = 20 * 1024 * 1024,
        maxDepth: Int = 12
    ) -> [ProjectArtifactRecord] {
        let fm = FileManager.default
        let expandedRoots = Array(Set(
            roots
                .map { ($0 as NSString).expandingTildeInPath }
                .filter { fm.fileExists(atPath: $0) }
        ))

        struct Candidate: Sendable {
            let projectPath: String
            let artifactPath: String
            let signature: ArtifactSignature
            let locked: Bool
        }

        var candidates: [Candidate] = []
        var visitedDirs = Set<String>()

        for root in expandedRoots {
            var stack: [(String, Int)] = [(root, 0)]
            while let (dirPath, depth) = stack.popLast() {
                guard visitedDirs.insert(dirPath).inserted else { continue }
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
                        if hasMarker {
                            let locks: [String]
                            switch name {
                            case ".venv", "venv": locks = ["uv.lock", "poetry.lock", "Pipfile.lock"]
                            case "target": locks = ["Cargo.lock"]
                            case ".build": locks = ["Package.resolved"]
                            case "Pods": locks = ["Podfile.lock"]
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
            guard let measured = scanner.measurePath(cand.artifactPath),
                  measured.allocatedBytes >= minBytes else { return }

            let lastActivity = projectLastActivityDate(projectPath: cand.projectPath, fallback: measured.lastModified)
            let inactiveDays = max(0, Int(Date().timeIntervalSince(lastActivity) / 86_400))
            let procs = openFiles?.processesUsing(prefix: cand.projectPath) ?? []
            let projName = (cand.projectPath as NSString).lastPathComponent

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
                    || ContextEnricher.protectedByRepository(cand.artifactPath),
                hasLockfile: cand.locked
            )
            collected.append(record)
        }

        return collected.items.sorted { $0.allocatedBytes > $1.allocatedBytes }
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
            category: "Сборочные артефакты проектов",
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

    private func projectLastActivityDate(projectPath: String, fallback: Date) -> Date {
        let fm = FileManager.default
        var newest = fallback
        let probeNames = [".git/index", ".git/HEAD", "package.json", "Cargo.toml", "Package.swift", "pyproject.toml"]
        for rel in probeNames {
            let p = (projectPath as NSString).appendingPathComponent(rel)
            var st = stat()
            if lstat(p, &st) == 0 {
                let d = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                if d > newest { newest = d }
            }
        }
        if let entries = try? fm.contentsOfDirectory(atPath: projectPath) {
            for name in entries.prefix(30) where !Self.skipDescentNames.contains(name) {
                let p = (projectPath as NSString).appendingPathComponent(name)
                var st = stat()
                if lstat(p, &st) == 0 {
                    let d = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                    if d > newest { newest = d }
                }
            }
        }
        return newest
    }
}
