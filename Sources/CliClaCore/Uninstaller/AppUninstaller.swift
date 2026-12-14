import Foundation

public struct InstalledAppRecord: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String { appPath }
    public let name: String
    public let bundleId: String
    public let executableName: String
    public let appPath: String
    public let appBytes: Int64
    public let relatedPaths: [RelatedAppArtifact]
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

    public init(path: String, kind: String, bytes: Int64, launchdLabel: String? = nil) {
        self.path = path
        self.kind = kind
        self.bytes = bytes
        self.launchdLabel = launchdLabel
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
        appDirectories: [String] = ["/Applications", "\(NSHomeDirectory())/Applications"]
    ) -> [InstalledAppRecord] {
        let fm = FileManager.default
        let openFiles = enricher.snapshotOpenFiles()
        var records: [InstalledAppRecord] = []

        for dir in appDirectories {
            guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for entry in entries where entry.hasSuffix(".app") {
                let appPath = (dir as NSString).appendingPathComponent(entry)
                // Skip protected Apple system apps
                let plistPath = (appPath as NSString).appendingPathComponent("Contents/Info.plist")
                guard let plist = NSDictionary(contentsOfFile: plistPath) else { continue }
                let bundleId = (plist["CFBundleIdentifier"] as? String) ?? ""
                if bundleId.hasPrefix("com.apple.") { continue }

                let displayName = (plist["CFBundleDisplayName"] as? String)
                    ?? (plist["CFBundleName"] as? String)
                    ?? (entry as NSString).deletingPathExtension
                let execName = (plist["CFBundleExecutable"] as? String) ?? displayName

                let appSize = scanner.measurePath(appPath)?.allocatedBytes ?? 0
                let related = findRelatedArtifacts(
                    bundleId: bundleId,
                    appName: displayName,
                    execName: execName
                )
                let running = !openFiles.processesUsing(prefix: appPath).isEmpty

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

        return records.sorted { $0.totalBytes > $1.totalBytes }
    }

    public func findRelatedArtifacts(
        bundleId: String,
        appName: String,
        execName: String
    ) -> [RelatedAppArtifact] {
        let fm = FileManager.default
        let lowerBundle = bundleId.lowercased()
        let normName = InstalledAppsGraph.normalize(appName)
        let normExec = InstalledAppsGraph.normalize(execName)

        // Exact matchers only (no loose 2-char substring matches)
        func matchesEntry(_ entryName: String) -> Bool {
            let lower = entryName.lowercased()
            let base = (lower as NSString).deletingPathExtension
            let normEntry = InstalledAppsGraph.normalize(entryName)

            if !lowerBundle.isEmpty {
                if lower == lowerBundle || base == lowerBundle || lower.hasPrefix(lowerBundle + ".") {
                    return true
                }
                // Group containers: <TEAMID>.<bundleId>
                if lower.hasSuffix("." + lowerBundle) {
                    return true
                }
            }
            if normName.count >= 4 && (normEntry == normName || normEntry == normExec) {
                return true
            }
            return false
        }

        let searchLocations: [(relative: String, kind: String)] = [
            ("Library/Application Support", "Application Support"),
            ("Library/Caches", "Caches"),
            ("Library/Preferences", "Preferences"),
            ("Library/Containers", "Containers"),
            ("Library/Group Containers", "Group Containers"),
            ("Library/HTTPStorages", "HTTPStorages"),
            ("Library/WebKit", "WebKit"),
            ("Library/Saved Application State", "Saved State"),
            ("Library/Logs", "Logs")
        ]

        var artifacts: [RelatedAppArtifact] = []
        var seen = Set<String>()

        for loc in searchLocations {
            let dirPath = (homeDirectory as NSString).appendingPathComponent(loc.relative)
            guard let items = try? fm.contentsOfDirectory(atPath: dirPath) else { continue }
            for item in items {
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
                if matchesEntry(plist) || (!label.isEmpty && matchesEntry(label)) {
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
                )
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
                    isSelected: !app.isRunning
                )
            )
        }

        return findings
    }
}
