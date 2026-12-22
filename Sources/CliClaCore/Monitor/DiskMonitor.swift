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

/// Remembers free space for a day, so a slow leak adds up instead of being forgotten at every check.
struct FreeSpaceTrend {
    private var samples: [(time: Date, bytes: Int64)] = []
    static let window: TimeInterval = 24 * 3600

    var last: Int64? { samples.last?.bytes }

    /// Adds a sample and returns how far it is below the best one of the last day.
    mutating func add(_ bytes: Int64, at time: Date) -> Int64 {
        samples.removeAll { time.timeIntervalSince($0.time) > Self.window || $0.time > time }
        let best = samples.map(\.bytes).max() ?? bytes
        samples.append((time, bytes))
        return max(0, best - bytes)
    }

    /// After an alert only new losses count.
    mutating func restart() { samples = Array(samples.suffix(1)) }
}

/// Ultra-lightweight background disk watcher (NO FSEvents storm).
/// Samples volume capacity periodically via statfs; ONLY runs a targeted diff-scan
/// against the SQLite snapshot cache when free space drops past the configured threshold.
public actor DiskMonitor {
    private let metricsCollector: SystemMetricsCollector
    private let scanner: DiskScanner
    private let cacheStore: ScanCacheStore

    private var trend = FreeSpaceTrend()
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
            let initial = metricsCollector.availableBytes()
            self.trend = FreeSpaceTrend()
            if let initial { _ = self.trend.add(initial, at: Date()) }
            self.lastMeasuredAvailableBytes = initial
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
        guard let current = metricsCollector.availableBytes() else { return nil }
        let now = Date()
        self.lastCheckTime = now
        self.lastMeasuredAvailableBytes = current

        let previous = trend.last ?? current
        let dropBytes = trend.add(current, at: now)
        let dropThresholdBytes = Int64(settings.dropThresholdMB) * 1_000_000
        let lowSpaceBytes = Int64(settings.lowSpaceWarningGB) * 1_000_000_000

        let crossedLowSpace = previous >= lowSpaceBytes && current < lowSpaceBytes
        guard dropBytes > 0, dropBytes >= dropThresholdBytes || crossedLowSpace else {
            return nil
        }
        trend.restart()

        let growers = await computeGrowthDiff(roots: roots)
        let summary: String
        if let top = growers.first {
            summary = "Папка \(top.name) выросла на +\(ByteFormat.string(top.deltaBytes)) (свободно \(ByteFormat.string(current)))."
        } else if dropBytes >= dropThresholdBytes {
            summary = "Свободное место уменьшилось на \(ByteFormat.string(dropBytes)) (осталось \(ByteFormat.string(current)))."
        } else {
            summary = "Мало свободного места на диске: осталось \(ByteFormat.string(current))."
        }

        let alert = MonitorAlert(
            timestamp: now,
            freeSpaceDropBytes: dropBytes,
            currentAvailableBytes: current,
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
        // The same detail as a full scan: a folder that was below the limit must not look brand new.
        let options = DiskScanner.Options()
        let currentStats = scanner.scanRoots(roots, options: options)
        await cacheStore.saveSnapshots(currentStats.nodes, roots: roots)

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
        /// A folder without an earlier size is new only when its surroundings were measured before.
        let measured = Set(previous.keys).union(previous.keys.map { ($0 as NSString).deletingLastPathComponent })
        func earlier(_ path: String) -> Int64? {
            if let known = previous[path] { return known }
            var parent = path
            while parent != "/", !parent.isEmpty {
                parent = (parent as NSString).deletingLastPathComponent
                if measured.contains(parent) { return 0 }
            }
            return nil
        }
        var grown: [String: FolderGrowthDelta] = [:]
        for node in current {
            guard let prev = earlier(node.path), node.allocatedBytes - prev >= minGrowthBytes else { continue }
            grown[node.path] = FolderGrowthDelta(path: node.path, name: node.name, previousBytes: prev,
                                                 currentBytes: node.allocatedBytes)
        }
        // Growth inside a listed subfolder belongs to that subfolder. `Library` grows with everything in it.
        var own = grown.mapValues(\.deltaBytes)
        for (path, delta) in grown {
            var parent = path
            while parent != "/", !parent.isEmpty {
                parent = (parent as NSString).deletingLastPathComponent
                if own[parent] != nil { own[parent]! -= delta.deltaBytes; break }
            }
        }
        return grown.values.filter { own[$0.path]! >= minGrowthBytes }.sorted {
            own[$0.path]! == own[$1.path]! ? $0.path < $1.path : own[$0.path]! > own[$1.path]!
        }
    }
}
