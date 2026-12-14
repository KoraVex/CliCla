import Foundation

/// Graph of installed GUI apps, CLI tools, Homebrew formulas/casks, and macOS pkg receipts.
/// Prevents naive name-matching false positives when detecting leftovers in ~/Library.
public struct InstalledAppsGraph: Sendable {
    public let bundleIdentifiers: Set<String>
    public let normalizedAppNames: Set<String>
    public let executableNames: Set<String>
    public let pkgReceipts: Set<String>
    public let brewPackages: Set<String>
    public let pathBinaries: Set<String>

    /// Protected system / Apple / generic vendor folders that must NEVER be auto-flagged as leftovers.
    public static let protectedLibraryNames: Set<String> = [
        "apple", "addressbook", "animoji", "app store", "askpermission", "callhistorydb",
        "callhistorytransactions", "clouddocs", "controlcenter", "crashreporter",
        "differentialprivacy", "diskimages", "facetime", "fileprovider", "icloudmailagent",
        "knowledge", "mobilesync", "music", "proapps", "spotlight", "syncservices",
        "com.apple", "cef", "google", "microsoft", "jetbrains", "adobe", "xcode",
        "instruments", "intelligenceflow", "motion", "pendingbugreports", "sesstorage",
        "appplaceholdersyncd", "locationaccessstored", "homeenergyd", "tipsd",
        "identityservicesd", "ilifemediabrowser", "clicla"
    ]

    public init(
        bundleIdentifiers: Set<String> = [],
        normalizedAppNames: Set<String> = [],
        executableNames: Set<String> = [],
        pkgReceipts: Set<String> = [],
        brewPackages: Set<String> = [],
        pathBinaries: Set<String> = []
    ) {
        self.bundleIdentifiers = bundleIdentifiers
        self.normalizedAppNames = normalizedAppNames
        self.executableNames = executableNames
        self.pkgReceipts = pkgReceipts
        self.brewPackages = brewPackages
        self.pathBinaries = pathBinaries
    }

    public static func buildFromSystem() -> InstalledAppsGraph {
        var bundleIDs = Set<String>()
        var appNames = Set<String>()
        var execNames = Set<String>()

        let appDirs = [
            "/Applications",
            "/System/Applications",
            "\(NSHomeDirectory())/Applications"
        ]

        let fm = FileManager.default
        for dir in appDirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                let appPath = (dir as NSString).appendingPathComponent(item)
                let baseName = (item as NSString).deletingPathExtension
                appNames.insert(normalize(baseName))

                let plistPath = (appPath as NSString).appendingPathComponent("Contents/Info.plist")
                if let dict = NSDictionary(contentsOfFile: plistPath) {
                    if let bid = dict["CFBundleIdentifier"] as? String {
                        bundleIDs.insert(bid.lowercased())
                        // Also index reverse-DNS vendor/product segments
                        for part in bid.lowercased().split(separator: ".") where part.count > 2 {
                            appNames.insert(String(part))
                        }
                    }
                    if let bname = dict["CFBundleName"] as? String {
                        appNames.insert(normalize(bname))
                    }
                    if let bexec = dict["CFBundleExecutable"] as? String {
                        execNames.insert(normalize(bexec))
                    }
                }
            }
        }

        // Spotlight index for apps installed outside /Applications (e.g. Setapp, ~/Downloads, Nix)
        let mdfind = ShellRunner.run(
            executable: "/usr/bin/mdfind",
            arguments: ["kMDItemContentType == 'com.apple.application-bundle'"],
            timeoutSeconds: 6
        )
        if mdfind.exitCode == 0 {
            for line in mdfind.stdout.split(separator: "\n") {
                let p = String(line)
                guard p.hasSuffix(".app") else { continue }
                let name = ((p as NSString).lastPathComponent as NSString).deletingPathExtension
                appNames.insert(normalize(name))
            }
        }

        // pkgutil receipts
        var pkgs = Set<String>()
        let pkgOut = ShellRunner.run(executable: "/usr/sbin/pkgutil", arguments: ["--pkgs"], timeoutSeconds: 5)
        if pkgOut.exitCode == 0 {
            for line in pkgOut.stdout.split(separator: "\n") {
                pkgs.insert(String(line).lowercased())
            }
        }

        // Homebrew casks & formulas
        var brewPkgs = Set<String>()
        let brewPaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        if let brewBin = brewPaths.first(where: { fm.isExecutableFile(atPath: $0) }) {
            let brewOut = ShellRunner.run(executable: brewBin, arguments: ["list", "-1"], timeoutSeconds: 5)
            if brewOut.exitCode == 0 {
                for line in brewOut.stdout.split(separator: "\n") {
                    brewPkgs.insert(normalize(String(line)))
                }
            }
        }

        // CLI binaries in PATH
        var binaries = Set<String>()
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/local/bin:/opt/homebrew/bin:/usr/bin"
        let extraDirs = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(NSHomeDirectory())/.local/bin",
            "\(NSHomeDirectory())/.cargo/bin",
            "\(NSHomeDirectory())/.bun/bin"
        ]
        let allBinDirs = Set(pathEnv.split(separator: ":").map(String.init) + extraDirs)
        for binDir in allBinDirs {
            guard let files = try? fm.contentsOfDirectory(atPath: binDir) else { continue }
            for f in files {
                binaries.insert(normalize(f))
            }
        }

        return InstalledAppsGraph(
            bundleIdentifiers: bundleIDs,
            normalizedAppNames: appNames,
            executableNames: execNames,
            pkgReceipts: pkgs,
            brewPackages: brewPkgs,
            pathBinaries: binaries
        )
    }

    /// Returns `true` if the given folder name in `~/Library/Application Support` or `Caches`
    /// is clearly owned by an installed app, CLI tool, Homebrew package, or Apple/system component.
    public func isLikelyInstalled(folderName: String) -> Bool {
        let lower = folderName.lowercased()
        let norm = Self.normalize(folderName)

        if lower.hasPrefix("com.apple.") || Self.protectedLibraryNames.contains(lower) || Self.protectedLibraryNames.contains(norm) {
            return true
        }
        if bundleIdentifiers.contains(lower) { return true }
        if normalizedAppNames.contains(norm) || executableNames.contains(norm) { return true }
        if brewPackages.contains(norm) || pathBinaries.contains(norm) { return true }

        // Known alias mappings (e.g. VS Code -> "Code", Anki -> "Anki2"/"AnkiProgramFiles")
        let aliases: [String: [String]] = [
            "code": ["visualstudiocode", "com.microsoft.vscode"],
            "anki2": ["anki"],
            "ankiprogramfiles": ["anki"],
            "ankihub": ["anki"],
            "yandexmusic": ["яндексмузыка", "ru.yandex.desktop.music"],
            "chitalka": ["читалка"],
            "sentientos": ["sentientos"],
            "paradoxinteractive": ["ck3", "stellaris", "eu4", "hoi4", "paradox"]
        ]
        if let mapped = aliases[norm] {
            for candidate in mapped {
                if normalizedAppNames.contains(candidate) || bundleIdentifiers.contains(candidate) {
                    return true
                }
            }
        }

        // Check pkg receipts substring match for longer names
        if norm.count >= 5 {
            if pkgReceipts.contains(where: { $0.contains(norm) }) {
                return true
            }
        }

        return false
    }

    public static func normalize(_ raw: String) -> String {
        raw.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
