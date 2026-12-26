import Foundation

/// Large or forgotten items outside the folders covered by the rules.
enum SystemLeftovers {
    /// A cask of type `pkg` keeps its installer after the installation. The installed program does not use it.
    static func caskInstallers(roots: [String] = ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"], scanner: DiskScanner,
                               minBytes: Int64 = 50 * 1024 * 1024) -> [Finding] {
        func children(_ path: String) -> [String] {
            guard CacheCatalog.isDirectory(path) else { return [] }
            return ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted()
                .filter { !$0.hasPrefix(".") }.map { path + "/" + $0 }
        }
        return roots.flatMap(children).flatMap { cask in
            children(cask).flatMap(children).compactMap { file -> Finding? in
                guard (file as NSString).pathExtension.lowercased() == "pkg", let node = scanner.measurePath(file),
                      node.allocatedBytes >= minBytes else { return nil }
                return Finding(
                    path: file, displayName: "Homebrew · " + (cask as NSString).lastPathComponent,
                    category: "Инструменты разработки", estimatedBytes: node.allocatedBytes, risk: .review,
                    source: .deterministicRule, explanation: "Установщик, который Homebrew хранит после установки программы.",
                    consequence: "Установленная программа продолжит работать. Для переустановки файл скачается снова.",
                    action: .moveToTrash).matchingSnapshot(node.scannedIdentity)
            }
        }
    }

    /// The first copy of a device that never finished has no manifest, so nothing can be restored from it.
    /// The folder itself stays protected by SafetyGuard.
    static func unfinishedBackups(root: String = NSHomeDirectory() + "/Library/Application Support/MobileSync/Backup",
                                  scanner: DiskScanner, now: Date = Date()) -> [Finding] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        return names.sorted().compactMap { name in
            let path = root + "/" + name
            guard CacheCatalog.isDirectory(path), !FileManager.default.fileExists(atPath: path + "/Manifest.db"),
                  let status = NSDictionary(contentsOfFile: path + "/Status.plist"),
                  let state = status["SnapshotState"] as? String, state != "finished",
                  let date = status["Date"] as? Date, now.timeIntervalSince(date) >= 24 * 3600,
                  let node = scanner.measurePath(path) else { return nil }
            let day = date.formatted(.iso8601.year().month().day())
            return Finding(
                path: path, displayName: "Незавершённая копия iPhone или iPad", category: "Резервные копии",
                estimatedBytes: node.allocatedBytes, risk: .personal, source: .systemCollector,
                explanation: "Копирование прервалось \(day). Восстановить устройство из этой копии нельзя.",
                consequence: "Удалите её в Finder: выберите устройство и нажмите «Управлять копиями».",
                action: .moveToTrash, isBlockedBySafety: true)
        }
    }

    /// Services for all users whose developer has no app left and whose program is not a command line tool. Removing them takes an administrator password.
    static func orphanedServices(graph: InstalledAppsGraph, library: String = "/Library") -> [Finding] {
        guard !graph.bundleIdentifiers.isEmpty else { return [] }
        func vendor(_ identifier: String) -> String? {
            let parts = identifier.lowercased().split(separator: ".")
            return parts.count >= 3 ? parts[0] + "." + parts[1] : nil
        }
        /// Shells and helpers in the same Library say nothing: they stay behind together with the service.
        func hasProgram(_ service: NSDictionary) -> Bool {
            let command = [service["Program"] as? String].compactMap { $0 } + (service["ProgramArguments"] as? [String] ?? [])
            let system = ["/bin/", "/sbin/", "/usr/bin/", "/usr/sbin/", "/usr/libexec/", "/System/"]
            guard let program = command.first(where: { path in path.hasPrefix("/") && !system.contains(where: path.hasPrefix) }) else { return false }
            return !program.hasPrefix(library + "/") && FileManager.default.fileExists(atPath: program)
        }
        let known = Set(graph.bundleIdentifiers.compactMap(vendor)).union(["com.apple"])
        return ["LaunchDaemons", "LaunchAgents"].flatMap { folder -> [Finding] in
            let base = library + "/" + folder
            let names = (try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []
            return names.sorted().compactMap { name in
                let path = base + "/" + name
                guard name.hasSuffix(".plist"), let service = NSDictionary(contentsOfFile: path), let label = service["Label"] as? String,
                      let owner = vendor(label), !known.contains(owner), !hasProgram(service) else { return nil }
                return Finding(
                    path: path, displayName: "Служба без программы: \(label)", category: "Остатки удалённых программ",
                    estimatedBytes: 4096, risk: .personal, source: .leftoverGraph,
                    explanation: "В папках программ нет ни одной программы этого разработчика.",
                    consequence: "CliCla не удаляет системные службы. Нужен деинсталлятор разработчика или пароль администратора.",
                    action: .moveToTrash, isBlockedBySafety: true)
            }
        }
    }
}
