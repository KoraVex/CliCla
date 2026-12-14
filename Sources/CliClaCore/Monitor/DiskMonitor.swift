import Foundation

public struct FolderGrowthDelta: Codable, Sendable, Identifiable, Equatable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let previousBytes: Int64
    public let currentBytes: Int64
    public var deltaBytes: Int64 { currentBytes - previousBytes }

    public init(path: String, name: String, previousBytes: Int64, currentBytes: Int64) {
        self.path = path
        self.name = name
        self.previousBytes = previousBytes
        self.currentBytes = currentBytes
    }
}

public struct MonitorAlert: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let timestamp: Date
    public let freeSpaceDropBytes: Int64
    public let currentAvailableBytes: Int64
    public let topGrowers: [FolderGrowthDelta]
    public let summary: String

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        freeSpaceDropBytes: Int64,
        currentAvailableBytes: Int64,
        topGrowers: [FolderGrowthDelta],
        summary: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.freeSpaceDropBytes = freeSpaceDropBytes
        self.currentAvailableBytes = currentAvailableBytes
        self.topGrowers = topGrowers
        self.summary = summary
    }
}

public struct MonitorSettings: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    /// Polling interval in minutes (default 15 min — ~0% CPU, no FSEvents storm).
    public var intervalMinutes: Int
    /// Trigger diff-scan only when free space drops by at least this many MB since last sample.
    public var dropThresholdMB: Int
    /// Warn when free space falls below this threshold in GB.
    public var lowSpaceWarningGB: Int

    public init(
        isEnabled: Bool = true,
        intervalMinutes: Int = 15,
        dropThresholdMB: Int = 1500,
        lowSpaceWarningGB: Int = 15
    ) {
        self.isEnabled = isEnabled
        self.intervalMinutes = intervalMinutes
        self.dropThresholdMB = dropThresholdMB
        self.lowSpaceWarningGB = lowSpaceWarningGB
    }
}

/// Ultra-lightweight background disk watcher (NO FSEvents storm).
/// Samples volume capacity periodically via URLResourceValues; ONLY runs a targeted diff-scan
/// against the SQLite snapshot cache when free space drops past the configured threshold.
public actor DiskMonitor {
    private let metricsCollector: SystemMetricsCollector
    private let scanner: DiskScanner
    private let cacheStore: ScanCacheStore

    private var lastSampledAvailableBytes: Int64?
    private var monitorTask: Task<Void, Never>?
    public private(set) var recentAlerts: [MonitorAlert] = []
    public private(set) var lastCheckTime: Date?
    public private(set) var lastMeasuredAvailableBytes: Int64?

    public init(
        metricsCollector: SystemMetricsCollector = SystemMetricsCollector(),
        scanner: DiskScanner = DiskScanner(),
        cacheStore: ScanCacheStore = ScanCacheStore()
    ) {
        self.metricsCollector = metricsCollector
        self.scanner = scanner
        self.cacheStore = cacheStore
    }

    public func start(
        settings: MonitorSettings,
        onAlert: @escaping @Sendable (MonitorAlert) -> Void
    ) {
        stop()
        guard settings.isEnabled else { return }
        let interval = max(1, settings.intervalMinutes)

        monitorTask = Task {
            // Take initial baseline sample immediately without triggering an alert
            let initial = metricsCollector.collectVolumeMetrics()
            self.lastSampledAvailableBytes = initial.availableBytes
            self.lastMeasuredAvailableBytes = initial.availableBytes
            self.lastCheckTime = Date()

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval * 60))
                if Task.isCancelled { break }
                if let alert = await self.checkOnce(settings: settings) {
                    onAlert(alert)
                }
            }
        }
    }

    public func stop() {
        monitorTask?.cancel()
        monitorTask = nil
    }

    /// Runs one lightweight statfs check; performs a diff-scan ONLY if free space dropped
    /// by >= `settings.dropThresholdMB` or fell below `settings.lowSpaceWarningGB`.
    public func checkOnce(
        settings: MonitorSettings,
        roots: [String] = CliClaOrchestrator.defaultScanRoots
    ) async -> MonitorAlert? {
        let current = metricsCollector.collectVolumeMetrics()
        let now = Date()
        self.lastCheckTime = now
        self.lastMeasuredAvailableBytes = current.availableBytes

        let previous = lastSampledAvailableBytes ?? current.availableBytes
        self.lastSampledAvailableBytes = current.availableBytes

        let dropBytes = max(0, previous - current.availableBytes)
        let dropThresholdBytes = Int64(settings.dropThresholdMB) * 1024 * 1024
        let lowSpaceBytes = Int64(settings.lowSpaceWarningGB) * 1024 * 1024 * 1024

        guard dropBytes >= dropThresholdBytes || current.availableBytes < lowSpaceBytes else {
            return nil
        }

        let growers = await computeGrowthDiff(roots: roots)
        let summary: String
        if let top = growers.first {
            summary = "Папка \(top.name) выросла на +\(ByteFormat.string(top.deltaBytes)) (свободно \(ByteFormat.string(current.availableBytes)))."
        } else if dropBytes >= dropThresholdBytes {
            summary = "Свободное место уменьшилось на \(ByteFormat.string(dropBytes)) (осталось \(ByteFormat.string(current.availableBytes)))."
        } else {
            summary = "Мало свободного места на диске: осталось \(ByteFormat.string(current.availableBytes))."
        }

        let alert = MonitorAlert(
            timestamp: now,
            freeSpaceDropBytes: dropBytes,
            currentAvailableBytes: current.availableBytes,
            topGrowers: growers,
            summary: summary
        )
        recentAlerts.insert(alert, at: 0)
        if recentAlerts.count > 30 {
            recentAlerts.removeLast()
        }
        return alert
    }

    /// Compares current folder sizes against the last SQLite snapshot and returns top growing folders.
    public func computeGrowthDiff(
        roots: [String] = CliClaOrchestrator.defaultScanRoots,
        minGrowthBytes: Int64 = 50 * 1024 * 1024
    ) async -> [FolderGrowthDelta] {
        let previousMap = await cacheStore.loadPreviousBytes()
        let currentStats = scanner.scanRoots(roots, options: DiskScanner.Options(minTopLevelBytes: minGrowthBytes))
        await cacheStore.saveSnapshots(currentStats.nodes)

        return Self.diffSnapshots(
            previous: previousMap,
            current: currentStats.nodes,
            minGrowthBytes: minGrowthBytes
        )
    }

    /// Pure function for easy deterministic unit testing.
    public static func diffSnapshots(
        previous: [String: Int64],
        current: [ScannedNode],
        minGrowthBytes: Int64 = 50 * 1024 * 1024
    ) -> [FolderGrowthDelta] {
        var deltas: [FolderGrowthDelta] = []
        for node in current {
            let prev = previous[node.path] ?? 0
            let diff = node.allocatedBytes - prev
            if diff >= minGrowthBytes {
                deltas.append(
                    FolderGrowthDelta(
                        path: node.path,
                        name: node.name,
                        previousBytes: prev,
                        currentBytes: node.allocatedBytes
                    )
                )
            }
        }
        return deltas.sorted { $0.deltaBytes > $1.deltaBytes }
    }
}
