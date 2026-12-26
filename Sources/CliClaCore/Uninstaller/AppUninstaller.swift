import Foundation
import AppKit
import Security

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
    /// Installed by a package or the App Store for every user. Only Finder can ask for the password.
    public let needsAdministrator: Bool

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
        self.needsAdministrator = !AppUninstaller.canMove(appPath)
    }
}

public struct RelatedAppArtifact: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String { path }
    public let path: String
    public let kind: String
    public let bytes: Int64
    public let launchdLabel: String?
    public let identity: FileIdentity?
    /// Shown so that nothing is hidden, never offered for removal.
    public let needsAdministrator: Bool

    public init(path: String, kind: String, bytes: Int64, launchdLabel: String? = nil, needsAdministrator: Bool = false) {
        self.path = path
        self.kind = kind
        self.bytes = bytes
        self.launchdLabel = launchdLabel
        self.identity = FileIdentity(path: path)
        self.needsAdministrator = needsAdministrator
    }
}

/// Smart macOS application uninstaller that resolves all related Library artifacts
/// via `CFBundleIdentifier`, `CFBundleName`, `CFBundleExecutable`, and `LaunchAgents`
/// without naive substring false positives.
public final class AppUninstaller: Sendable {
    private let scanner: DiskScanner
    private let enricher: ContextEnricher
    private let homeDirectory: String
    private let systemLibrary: String

    public init(
        scanner: DiskScanner = DiskScanner(),
        enricher: ContextEnricher = ContextEnricher(),
        homeDirectory: String = NSHomeDirectory(),
        systemLibrary: String = "/Library"
    ) {
        self.systemLibrary = systemLibrary
        self.scanner = scanner
        self.enricher = enricher
        self.homeDirectory = homeDirectory
    }

    /// Moving a folder needs write access to the folder itself and to its parent.
    static func canMove(_ path: String) -> Bool {
        access((path as NSString).deletingLastPathComponent, W_OK) == 0 && access(path, W_OK) == 0
    }

    /// Apps in the folder and in vendor subfolders (Adobe, Setapp, Utilities). Never looks inside an app or behind a link.
    /// Returns nil when the folder itself cannot be read.
    static func bundles(in directory: String, depth: Int = 3) -> [String]? {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return nil }
        var found: [String] = []
        for entry in entries.sorted() where !entry.hasPrefix(".") {
            let path = (directory as NSString).appendingPathComponent(entry)
            guard CacheCatalog.isDirectory(path) else { continue }
            if entry.lowercased().hasSuffix(".app") {
                found.append(path)
            } else if depth > 1, (entry as NSString).pathExtension.isEmpty || entry.contains(" ") {
                found += bundles(in: path, depth: depth - 1) ?? []
            }
        }
        return found
    }

    /// Games keep their data next to the app: `/Applications/Game/Game.app`. The folder belongs to the app only
    /// when no other app shares it.
    static func ownFolder(of appPath: String, in directory: String, bundles: [String]) -> String? {
        let folder = (appPath as NSString).deletingLastPathComponent
        guard (folder as NSString).deletingLastPathComponent == directory,
              !["Utilities", "Setapp"].contains((folder as NSString).lastPathComponent),
              bundles.filter({ $0.hasPrefix(folder + "/") }) == [appPath] else { return nil }
        return folder
    }

    /// Extensions and login helpers live inside the app and leave their own containers.
    static func embeddedIdentifiers(_ appPath: String) -> [String] {
        ["Contents/PlugIns", "Contents/Extensions", "Contents/Library/LoginItems"].flatMap { folder -> [String] in
            let root = (appPath as NSString).appendingPathComponent(folder)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
            return names.compactMap { name in
                guard name.hasSuffix(".appex") || name.hasSuffix(".app") else { return nil }
                let plist = NSDictionary(contentsOfFile: "\(root)/\(name)/Contents/Info.plist")
                return plist?["CFBundleIdentifier"] as? String
            }
        }
    }

    /// Shared folders named in the app's signature. A guess by name would take data that belongs to its neighbours.
    static func appGroups(_ appPath: String) -> [String] {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: appPath) as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let entitlements = (info as? [String: Any])?[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    public func discoverInstalledApps(
        appDirectories: [String] = ["/Applications", "\(NSHomeDirectory())/Applications"],
        token: ScanCancellationToken? = nil
    ) -> [InstalledAppRecord] {
        let openFiles = enricher.snapshotOpenFiles()
        var records: [InstalledAppRecord] = []
        let index = libraryIndex()

        for dir in appDirectories {
            let bundles = Self.bundles(in: dir) ?? []
            for appPath in bundles {
                if token?.isCancelled == true { return [] }
                let entry = (appPath as NSString).lastPathComponent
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
                var related = protected ? [] : findRelatedArtifacts(
                    bundleId: bundleId,
                    appName: displayName,
                    embedded: Self.embeddedIdentifiers(appPath),
                    groups: Self.appGroups(appPath),
                    index: index
                )
                // Some games have no identifier. CliCla does not remove them, but their real size still matters.
                if !protected || bundleId.isEmpty, let folder = Self.ownFolder(of: appPath, in: dir, bundles: bundles) {
                    let bytes = (scanner.measurePath(folder, token: token)?.allocatedBytes ?? 0) - appSize
                    if bytes > 0 {
                        related.insert(RelatedAppArtifact(path: folder, kind: "App Folder", bytes: bytes,
                            needsAdministrator: !Self.canMove(appPath) || !Self.canMove(folder)), at: 0)
                    }
                }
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

    private typealias LibraryIndex = [(directory: String, kind: String, names: [String], system: Bool)]
    private func libraryIndex() -> LibraryIndex {
        let searchLocations: [(relative: String, kind: String)] = [
            ("Library/Application Support", "Application Support"),
            ("Library/Caches", "Caches"),
            ("Library/Preferences", "Preferences"),
            ("Library/Containers", "Containers"),
            ("Library/HTTPStorages", "HTTPStorages"),
            ("Library/WebKit", "WebKit"),
            ("Library/Saved Application State", "Saved State"),
            ("Library/Logs", "Logs"),
            ("Library/Cookies", "Cookies"),
            ("Library/Preferences/ByHost", "Preferences"),
            ("Library/Application Scripts", "Application Scripts"),
            ("Library/Group Containers", "Group Containers")
        ]
        let shared: [(relative: String, kind: String)] = [
            ("Application Support", "Application Support"), ("Caches", "Caches"), ("Preferences", "Preferences"),
            ("Logs", "Logs"), ("LaunchAgents", "LaunchAgent"), ("LaunchDaemons", "LaunchDaemon"),
            ("PrivilegedHelperTools", "Privileged Helper")
        ]
        func names(_ dir: String) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] }
        return searchLocations.map { location in
            let dir = (homeDirectory as NSString).appendingPathComponent(location.relative)
            return (dir, location.kind, names(dir), false)
        } + shared.map { location in
            let dir = (systemLibrary as NSString).appendingPathComponent(location.relative)
            return (dir, location.kind, names(dir), true)
        }
    }

    private func findRelatedArtifacts(bundleId: String, appName: String, embedded: [String] = [], groups: [String] = [],
                                      index: LibraryIndex) -> [RelatedAppArtifact] {
        let fm = FileManager.default
        let lowerBundle = bundleId.lowercased()
        guard !lowerBundle.isEmpty, !lowerBundle.hasPrefix("com.apple."), lowerBundle != "com.clicla.app" else { return [] }
        // Helpers frequently reuse the parent executable. Team containers can have several owners.
        func matchesEntry(_ name: String, agent: Bool = false) -> Bool {
            let lower = name.lowercased()
            if agent { return lower == lowerBundle || lower.hasPrefix(lowerBundle + ".") }
            return lower == lowerBundle || lower == lowerBundle + ".plist" ||
                lower == lowerBundle + ".savedstate" || lower == lowerBundle + ".binarycookies" ||
                lower == lowerBundle + ".shipit" || (appName.count >= 4 && lower == appName.lowercased())
        }
        // An embedded identifier counts only when it extends the identifier of the app itself.
        let nested = Set(embedded.map { $0.lowercased() }.filter { $0.hasPrefix(lowerBundle + ".") })
        let declared = Set(groups.map { $0.lowercased() }.filter { !$0.contains("com.apple.") })
        func isHostPreference(_ name: String) -> Bool {
            let lower = name.lowercased()
            guard lower.hasPrefix(lowerBundle + "."), lower.hasSuffix(".plist") else { return false }
            return UUID(uuidString: String(lower.dropFirst(lowerBundle.count + 1).dropLast(6))) != nil
        }
        func belongs(_ name: String, _ location: LibraryIndex.Element) -> Bool {
            let lower = name.lowercased()
            if location.system, ["LaunchAgent", "LaunchDaemon", "Privileged Helper"].contains(location.kind) {
                return matchesEntry(name, agent: true)
            }
            switch location.kind {
            case "Group Containers": return declared.contains(lower)
            case "Application Scripts": return lower == lowerBundle || nested.contains(lower) || declared.contains(lower)
            case "Preferences" where location.directory.hasSuffix("/ByHost"): return isHostPreference(name)
            case "Containers", "HTTPStorages", "WebKit", "Caches": return matchesEntry(name) || nested.contains(lower)
            default: return matchesEntry(name)
            }
        }
        var artifacts: [RelatedAppArtifact] = []
        var seen = Set<String>()

        for loc in index {
            let dirPath = loc.directory
            for item in loc.names {
                guard belongs(item, loc) else { continue }
                let fullPath = (dirPath as NSString).appendingPathComponent(item)
                guard seen.insert(fullPath).inserted else { continue }
                let bytes = scanner.measurePath(fullPath)?.allocatedBytes ?? 0
                artifacts.append(RelatedAppArtifact(path: fullPath, kind: loc.kind, bytes: bytes,
                                                    needsAdministrator: loc.system))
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

        if includeAppBundle, !app.needsAdministrator {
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

        for art in app.relatedPaths where !art.needsAdministrator {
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
