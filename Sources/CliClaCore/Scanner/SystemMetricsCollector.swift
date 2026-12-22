import Foundation

/// Collects honest macOS APFS volume metrics (Physical Used, Purgeable/Snapshots, Available)
/// plus system-level "System Data" sources invisible to standard directory scans.
public struct SystemMetricsCollector: Sendable {
    public init() {}

    public func availableBytes() -> Int64? {
        var fs = statfs()
        guard statfs("/", &fs) == 0 else { return nil }
        return Int64(fs.f_bavail) * Int64(fs.f_bsize)
    }

    public func collectVolumeMetrics(path: String = "/", includeSnapshots: Bool = true) -> DiskMetrics {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]

        var total: Int64 = 0
        var available: Int64 = 0
        var importantAvailable: Int64 = 0

        if let values = try? url.resourceValues(forKeys: keys) {
            total = Int64(values.volumeTotalCapacity ?? 0)
            available = Int64(values.volumeAvailableCapacity ?? 0)
            importantAvailable = values.volumeAvailableCapacityForImportantUsage ?? available
        }

        let physicallyUsed = max(0, total - available)
        let purgeable = max(0, importantAvailable - available)
        let snapshots = includeSnapshots ? listLocalAPFSSnapshots() : []

        return DiskMetrics(
            totalBytes: total,
            physicallyUsedBytes: physicallyUsed,
            availableBytes: available,
            importantAvailableBytes: importantAvailable,
            purgeableBytes: purgeable,
            localSnapshots: snapshots,
            hasCloneEstimateCaveat: true,
            appleModelsBytes: AppleModels.installedBytes()
        )
    }

    public func hasFullDiskAccess() -> Bool {
        // TCC-protected path check: reading ~/Library/Safari or ~/.Trash metadata
        let home = NSHomeDirectory()
        let probes = [
            "\(home)/Library/Safari",
            "\(home)/.Trash",
            "\(home)/Library/Mail"
        ]
        for probe in probes {
            if FileManager.default.fileExists(atPath: probe) {
                if (try? FileManager.default.contentsOfDirectory(atPath: probe)) != nil {
                    return true
                }
            }
        }
        return false
    }

    public func listLocalAPFSSnapshots() -> [String] {
        let output = ShellRunner.run(executable: "/usr/bin/tmutil", arguments: ["listlocalsnapshots", "/"])
        guard output.exitCode == 0 else { return [] }
        return output.stdout
            .split(separator: "\n")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.contains("com.apple.TimeMachine") || $0.hasPrefix("com.apple.") }
    }

    /// Generates system-level findings for native macOS sources (Time Machine snapshots,
    /// unavailable Xcode simulators, Homebrew cache, iOS device backups).
    public func collectSystemFindings(scanner: DiskScanner) -> [Finding] {
        var findings: [Finding] = []

        // 1. APFS Local Time Machine Snapshots
        let snapshots = listLocalAPFSSnapshots()
        if !snapshots.isEmpty {
            findings.append(
                Finding(
                    path: "/.MobileBackups",
                    displayName: "Локальные снимки Time Machine (\(snapshots.count) шт.)",
                    category: "Снимки APFS",
                    estimatedBytes: 0,
                    isApproximateSize: true,
                    risk: .review,
                    source: .systemCollector,
                    explanation: "Локальные APFS-снимки Time Machine занимают скрытое пространство («Системные данные»).",
                    consequence: "Будут удалены локальные снимки, внешние резервные копии не пострадают.",
                    action: .nativeCommand(
                        executable: "/usr/bin/tmutil",
                        arguments: ["thinlocalsnapshots", "/", "999999999999", "4"],
                        displayCommand: "tmutil thinlocalsnapshots / 999999999999 4"
                    ),
                    warnings: ["Точный объём снимков APFS macOS вычисляет только при их прореживании."]
                )
            )
        }

        // 2. Homebrew cache (native `brew cleanup`)
        let brewPaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        if let brewBin = brewPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            let cachePathRes = ShellRunner.run(executable: brewBin, arguments: ["--cache"])
            let cachePath = cachePathRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if cachePathRes.exitCode == 0, cachePath.hasPrefix("/"),
               let node = scanner.measurePath(cachePath), let preview = BrewPreview.run(brewBin) {
                var candidate = Finding(
                        path: cachePath,
                        displayName: "Очистка Homebrew",
                        category: "Инструменты разработки",
                        estimatedBytes: preview.bytes,
                        isApproximateSize: true,
                        risk: .review,
                        source: .systemCollector,
                        explanation: "Размер кэша \(ByteFormat.string(node.allocatedBytes)). Пробный запуск Homebrew нашёл объектов: \(preview.count). Показана оценка менеджера.",
                        consequence: "Homebrew также может удалить устаревшие версии пакетов вне кэша. Проверьте brew cleanup -n --prune=all.",
                        action: .nativeCommand(
                            executable: brewBin,
                            arguments: ["cleanup", "--prune=all"],
                            displayCommand: "brew cleanup --prune=all"
                        )
                    )
                candidate.previewDigest = preview.digest
                findings.append(candidate)
            }
        }

        // 3. Unavailable Xcode Simulators (via `xcrun simctl`)
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/xcrun") {
            let simCheck = ShellRunner.run(executable: "/usr/bin/xcrun", arguments: ["simctl", "list", "devices", "unavailable"])
            if simCheck.exitCode == 0 && simCheck.stdout.contains("(") && simCheck.stdout.contains(")") {
                let unavailableLines = simCheck.stdout
                    .split(separator: "\n")
                    .filter { $0.contains("unavailable") || $0.contains("Shutdown") }
                if !unavailableLines.isEmpty {
                    findings.append(
                        Finding(
                            path: "\(NSHomeDirectory())/Library/Developer/CoreSimulator/Devices",
                            displayName: "Недоступные симуляторы Xcode",
                            category: "Xcode / Разработка",
                            estimatedBytes: 0,
                            isApproximateSize: true,
                            risk: .safe,
                            source: .systemCollector,
                            explanation: "Устаревшие симуляторы iOS/watchOS от старых версий Xcode.",
                            consequence: "Удалятся только недоступные симуляторы через штатный xcrun simctl.",
                            action: .nativeCommand(
                                executable: "/usr/bin/xcrun",
                                arguments: ["simctl", "delete", "unavailable"],
                                displayCommand: "xcrun simctl delete unavailable"
                            )
                        )
                    )
                }
            }
        }

        // 4. Docker Desktop disk image (use native `docker system prune`, never raw rm -rf!)
        let dockerPaths = ["/opt/homebrew/bin/docker", "/usr/local/bin/docker"]
        let dockerRaw = "\(NSHomeDirectory())/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"
        if let dockerBin = dockerPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
           let node = scanner.measurePath(dockerRaw),
           node.allocatedBytes > 1024 * 1024 * 1024 {
            findings.append(
                Finding(
                    path: dockerRaw,
                    displayName: "Docker Desktop: неиспользуемые образы и кэш",
                    category: "VM и AI-рантаймы",
                    // Only Docker knows how much of its disk is unused, and it tells after the cleanup.
                    estimatedBytes: 0,
                    isApproximateSize: true,
                    risk: .review,
                    source: .systemCollector,
                    explanation: "Образ диска Docker занимает \(ByteFormat.string(node.allocatedBytes)), освободится только неиспользуемая часть. Очищать можно только штатной командой `docker system prune`, не удаляя Docker.raw вручную.",
                    consequence: "Удалятся остановленные контейнеры, неиспользуемые сети и dangling-образы.",
                    action: .nativeCommand(
                        executable: dockerBin,
                        arguments: ["system", "prune", "-f"],
                        displayCommand: "docker system prune -f"
                    ),
                    warnings: ["Требуется запущенный Docker Desktop; освободится часть объёма внутри Docker.raw."]
                )
            )
        }

        // 5. iOS MobileSync Backups (Risk C — personal, just report if large)
        let mobileSyncPath = "\(NSHomeDirectory())/Library/Application Support/MobileSync/Backup"
        if let node = scanner.measurePath(mobileSyncPath), node.allocatedBytes > 500 * 1024 * 1024 {
            findings.append(
                Finding(
                    path: mobileSyncPath,
                    displayName: "Резервные копии iPhone/iPad (MobileSync)",
                    category: "Резервные копии",
                    estimatedBytes: node.allocatedBytes,
                    risk: .personal,
                    source: .systemCollector,
                    explanation: "Локальные бэкапы устройств iOS. Помечены как личные данные.",
                    consequence: "Удаление сотрёт локальные резервные копии iPhone/iPad.",
                    action: .moveToTrash
                )
            )
        }

        return findings
    }
}
