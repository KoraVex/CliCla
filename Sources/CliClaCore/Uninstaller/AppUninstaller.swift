import Foundation
import AppKit

public struct InstalledAppRecord: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String { appPath }
    public let name: String
    public let bundleId: String
    public let executableName: String
    public let appPath: String
    public let identity: FileIdentity?
    public var protected: Bool {
        bundleId.isEmpty || bundleId.lowercased().hasPrefix("com.apple.") ||
        bundleId.lowercased() == "com.clicla.app" || identity == nil
    }
    public let appBytes: Int64
    public fileprivate(set) var relatedPaths: [RelatedAppArtifact]
    public let isRunning: Bool

    public var totalBytes: Int64 {
        appBytes + relatedPaths.reduce(0) { $0 + $1.bytes }
    }

    public init(
        name: String,
        bundleId: String,
        executableName: String,
        appPath: String,
        appBytes: Int64,
        relatedPaths: [RelatedAppArtifact],
        isRunning: Bool = false
    ) {
        self.name = name
        self.bundleId = bundleId
        self.executableName = executableName
        self.appPath = appPath
        self.identity = FileIdentity(path: appPath)
        self.appBytes = appBytes
        self.relatedPaths = relatedPaths
        self.isRunning = isRunning
    }
}

public struct RelatedAppArtifact: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String { path }
    public let path: String
    public let kind: String
    public let bytes: Int64
    public let launchdLabel: String?
    public let identity: FileIdentity?

    public init(path: String, kind: String, bytes: Int64, launchdLabel: String? = nil) {
        self.path = path
        self.kind = kind
        self.bytes = bytes
        self.launchdLabel = launchdLabel
        self.identity = FileIdentity(path: path)
    }
}

/// Smart macOS application uninstaller that resolves all related Library artifacts
/// via `CFBundleIdentifier`, `CFBundleName`, `CFBundleExecutable`, and `LaunchAgents`
/// without naive substring false positives.
public final class AppUninstaller: Sendable {
    private let scanner: DiskScanner
    private let enricher: ContextEnricher
    private let homeDirectory: String

    public init(
        scanner: DiskScanner = DiskScanner(),
        enricher: ContextEnricher = ContextEnricher(),
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.scanner = scanner
        self.enricher = enricher
        self.homeDirectory = homeDirectory
    }

    public func discoverInstalledApps(
        appDirectories: [String] = ["/Applications", "\(NSHomeDirectory())/Applications"],
        token: ScanCancellationToken? = nil
    ) -> [InstalledAppRecord] {
        let fm = FileManager.default
        let openFiles = enricher.snapshotOpenFiles()
        var records: [InstalledAppRecord] = []
        let index = libraryIndex()

        for dir in appDirectories {
            guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for entry in entries where entry.hasSuffix(".app") {
                if token?.isCancelled == true { return [] }
                let appPath = (dir as NSString).appendingPathComponent(entry)
                guard CacheCatalog.isDirectory(appPath) else { continue }
                let plistPath = (appPath as NSString).appendingPathComponent("Contents/Info.plist")
                guard let plist = NSDictionary(contentsOfFile: plistPath) else { continue }
                let bundleId = (plist["CFBundleIdentifier"] as? String) ?? ""
                let displayName = ["CFBundleDisplayName", "CFBundleName"].compactMap {
                    (plist[$0] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                }.first { !$0.isEmpty } ?? (entry as NSString).deletingPathExtension
                let execName = (plist["CFBundleExecutable"] as? String) ?? displayName
                let protected = bundleId.isEmpty || bundleId.lowercased().hasPrefix("com.apple.") ||
                    bundleId.lowercased() == "com.clicla.app"
                let appSize = scanner.measurePath(appPath, token: token)?.allocatedBytes ?? 0
                let related = protected ? [] : findRelatedArtifacts(
                    bundleId: bundleId,
                    appName: displayName,
                    index: index
                )
                let running = !openFiles.processesUsing(prefix: appPath).isEmpty ||
                    (!bundleId.isEmpty && !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty)

                records.append(
                    InstalledAppRecord(
                        name: displayName,
                        bundleId: bundleId,
                        executableName: execName,
                        appPath: appPath,
                        appBytes: appSize,
                        relatedPaths: related,
                        isRunning: running
                    )
                )
            }
        }

        let counts = Dictionary(grouping: records.flatMap(\.relatedPaths), by: \.path)
        return records.map { record in
            var unique = record
            unique.relatedPaths.removeAll { counts[$0.path]?.count != 1 }
            return unique
        }.sorted { $0.totalBytes > $1.totalBytes }
    }

    public func findRelatedArtifacts(
        bundleId: String,
        appName: String,
        execName: String
    ) -> [RelatedAppArtifact] {
        findRelatedArtifacts(bundleId: bundleId, appName: appName, index: libraryIndex())
    }

    private typealias LibraryIndex = [(directory: String, kind: String, names: [String])]
    private func libraryIndex() -> LibraryIndex {
        let searchLocations: [(relative: String, kind: String)] = [
            ("Library/Application Support", "Application Support"),
            ("Library/Caches", "Caches"),
            ("Library/Preferences", "Preferences"),
            ("Library/Containers", "Containers"),
            ("Library/HTTPStorages", "HTTPStorages"),
            ("Library/WebKit", "WebKit"),
            ("Library/Saved Application State", "Saved State"),
            ("Library/Logs", "Logs")
        ]

        return searchLocations.map { location in
            let dir = (homeDirectory as NSString).appendingPathComponent(location.relative)
            return (dir, location.kind, (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
        }
    }

    private func findRelatedArtifacts(bundleId: String, appName: String, index: LibraryIndex) -> [RelatedAppArtifact] {
        let fm = FileManager.default
        let lowerBundle = bundleId.lowercased()
        guard !lowerBundle.isEmpty, !lowerBundle.hasPrefix("com.apple."), lowerBundle != "com.clicla.app" else { return [] }
        // Helpers frequently reuse the parent executable. Team containers can have several owners.
        func matchesEntry(_ name: String, agent: Bool = false) -> Bool {
            let lower = name.lowercased()
            if agent { return lower == lowerBundle || lower.hasPrefix(lowerBundle + ".") }
            return lower == lowerBundle || lower == lowerBundle + ".plist" ||
                lower == lowerBundle + ".savedstate" || (appName.count >= 4 && lower == appName.lowercased())
        }
        var artifacts: [RelatedAppArtifact] = []
        var seen = Set<String>()

        for loc in index {
            let dirPath = loc.directory
            for item in loc.names {
                guard matchesEntry(item) else { continue }
                let fullPath = (dirPath as NSString).appendingPathComponent(item)
                guard seen.insert(fullPath).inserted else { continue }
                let bytes = scanner.measurePath(fullPath)?.allocatedBytes ?? 0
                artifacts.append(RelatedAppArtifact(path: fullPath, kind: loc.kind, bytes: bytes))
            }
        }

        // Also check ~/Library/LaunchAgents for matching plists
        let launchDir = (homeDirectory as NSString).appendingPathComponent("Library/LaunchAgents")
        if let plists = try? fm.contentsOfDirectory(atPath: launchDir) {
            for plist in plists where plist.hasSuffix(".plist") {
                let fullPath = (launchDir as NSString).appendingPathComponent(plist)
                let dict = NSDictionary(contentsOfFile: fullPath)
                let label = (dict?["Label"] as? String) ?? ""
                if matchesEntry(plist, agent: true) && matchesEntry(label, agent: true) {
                    if seen.insert(fullPath).inserted {
                        let bytes = scanner.measurePath(fullPath)?.allocatedBytes ?? 4096
                        artifacts.append(
                            RelatedAppArtifact(
                                path: fullPath,
                                kind: "LaunchAgent",
                                bytes: bytes,
                                launchdLabel: label.isEmpty ? nil : label
                            )
                        )
                    }
                }
            }
        }

        return artifacts.sorted { $0.bytes > $1.bytes }
    }

    /// Converts an `InstalledAppRecord` into a list of typed `Finding` items ready for `ActionExecutor`.
    public func buildUninstallFindings(for app: InstalledAppRecord, includeAppBundle: Bool = true) -> [Finding] {
        guard !app.protected else { return [] }
        var findings: [Finding] = []

        if includeAppBundle {
            findings.append(
                Finding(
                    path: app.appPath,
                    displayName: "\(app.name).app",
                    category: "Деинсталляция приложения",
                    estimatedBytes: app.appBytes,
                    risk: .review,
                    source: .leftoverGraph,
                    explanation: "Основной бандл приложения (\(app.bundleId)).",
                    consequence: "Приложение будет перенесено в Корзину.",
                    action: .moveToTrash,
                    warnings: app.isRunning ? ["Приложение сейчас запущено — закройте его перед удалением."] : [],
                    isSelected: !app.isRunning
                ).matchingSnapshot(app.identity)
            )
        }

        for art in app.relatedPaths {
            let action: ActionKind
            if let label = art.launchdLabel {
                action = .launchdBootoutAndTrash(label: label, plistPath: art.path)
            } else {
                action = .moveToTrash
            }

            findings.append(
                Finding(
                    path: art.path,
                    displayName: "\(app.name) — \(art.kind)",
                    category: "Хвосты приложения",
                    estimatedBytes: art.bytes,
                    risk: .review,
                    source: .leftoverGraph,
                    explanation: "Связанный файл/папка приложения \(app.name) в \(art.kind).",
                    consequence: "Будет перенесено в Корзину (можно восстановить).",
                    action: action,
                    isSelected: false
                ).matchingSnapshot(art.identity)
            )
        }

        return findings
    }
}
