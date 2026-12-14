import Foundation

public enum RiskLevel: String, Codable, Sendable, CaseIterable, Comparable {
    case safe = "A"
    case review = "B"
    case personal = "C"

    public var title: String {
        switch self {
        case .safe: return "Группа A — Безопасно"
        case .review: return "Группа B — Проверить"
        case .personal: return "Группа C — Личное / Не трогать"
        }
    }

    public var shortLabel: String {
        switch self {
        case .safe: return "Безопасно (A)"
        case .review: return "Проверить (B)"
        case .personal: return "Личное (C)"
        }
    }

    private var sortOrder: Int {
        switch self {
        case .safe: return 0
        case .review: return 1
        case .personal: return 2
        }
    }

    public static func < (lhs: RiskLevel, rhs: RiskLevel) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }
}

public enum ClassificationSource: String, Codable, Sendable {
    case deterministicRule = "rule"
    case leftoverGraph = "leftover_graph"
    case aiEstimate = "ai_estimate"
    case systemCollector = "system_collector"
    case unknown = "unknown"
}

public enum ActionKind: Codable, Sendable, Equatable, Hashable {
    case moveToTrash
    case directUnlink
    case nativeCommand(executable: String, arguments: [String], displayCommand: String)
    case launchdBootoutAndTrash(label: String, plistPath: String)

    public var displayName: String {
        switch self {
        case .moveToTrash: return "В Корзину"
        case .directUnlink: return "Удалить напрямую"
        case .nativeCommand(_, _, let display): return "Команда: \(display)"
        case .launchdBootoutAndTrash(let label, _): return "Выгрузить агент \(label) и в Корзину"
        }
    }
}

public struct DiskMetrics: Codable, Sendable, Equatable {
    public let totalBytes: Int64
    public let physicallyUsedBytes: Int64
    public let availableBytes: Int64
    public let importantAvailableBytes: Int64
    public let purgeableBytes: Int64
    public let localSnapshots: [String]
    public let hasCloneEstimateCaveat: Bool

    public init(
        totalBytes: Int64,
        physicallyUsedBytes: Int64,
        availableBytes: Int64,
        importantAvailableBytes: Int64,
        purgeableBytes: Int64,
        localSnapshots: [String],
        hasCloneEstimateCaveat: Bool = false
    ) {
        self.totalBytes = totalBytes
        self.physicallyUsedBytes = physicallyUsedBytes
        self.availableBytes = availableBytes
        self.importantAvailableBytes = importantAvailableBytes
        self.purgeableBytes = purgeableBytes
        self.localSnapshots = localSnapshots
        self.hasCloneEstimateCaveat = hasCloneEstimateCaveat
    }
}

public struct ScannedNode: Codable, Sendable, Identifiable, Equatable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let allocatedBytes: Int64
    public let fileCount: Int
    public let directoryCount: Int
    public let isDirectory: Bool
    public let lastModified: Date
    public let topChildrenNames: [String]
    public let hasHardlinksDeduplicated: Bool

    public init(
        path: String,
        name: String,
        allocatedBytes: Int64,
        fileCount: Int,
        directoryCount: Int,
        isDirectory: Bool,
        lastModified: Date,
        topChildrenNames: [String] = [],
        hasHardlinksDeduplicated: Bool = false
    ) {
        self.path = path
        self.name = name
        self.allocatedBytes = allocatedBytes
        self.fileCount = fileCount
        self.directoryCount = directoryCount
        self.isDirectory = isDirectory
        self.lastModified = lastModified
        self.topChildrenNames = topChildrenNames
        self.hasHardlinksDeduplicated = hasHardlinksDeduplicated
    }
}

public struct EnrichmentContext: Codable, Sendable, Equatable {
    public let openByProcesses: [String]
    public let hasGitRepo: Bool
    public let isGitDirty: Bool
    public let hasUnpushedCommits: Bool
    public let isEmptyDirectory: Bool
    public let topExtensions: [String]

    public init(
        openByProcesses: [String] = [],
        hasGitRepo: Bool = false,
        isGitDirty: Bool = false,
        hasUnpushedCommits: Bool = false,
        isEmptyDirectory: Bool = false,
        topExtensions: [String] = []
    ) {
        self.openByProcesses = openByProcesses
        self.hasGitRepo = hasGitRepo
        self.isGitDirty = isGitDirty
        self.hasUnpushedCommits = hasUnpushedCommits
        self.isEmptyDirectory = isEmptyDirectory
        self.topExtensions = topExtensions
    }

    public static let empty = EnrichmentContext()
}

public struct Finding: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let path: String
    public let displayName: String
    public let category: String
    public let estimatedBytes: Int64
    public let isApproximateSize: Bool
    public var risk: RiskLevel
    public let source: ClassificationSource
    public let explanation: String
    public let consequence: String
    public let action: ActionKind
    public let context: EnrichmentContext
    public var warnings: [String]
    public var isSelected: Bool
    public var isBlockedBySafety: Bool

    public init(
        id: String = UUID().uuidString,
        path: String,
        displayName: String,
        category: String,
        estimatedBytes: Int64,
        isApproximateSize: Bool = false,
        risk: RiskLevel,
        source: ClassificationSource,
        explanation: String,
        consequence: String,
        action: ActionKind,
        context: EnrichmentContext = .empty,
        warnings: [String] = [],
        isSelected: Bool = false,
        isBlockedBySafety: Bool = false
    ) {
        self.id = id
        self.path = path
        self.displayName = displayName
        self.category = category
        self.estimatedBytes = estimatedBytes
        self.isApproximateSize = isApproximateSize
        self.risk = risk
        self.source = source
        self.explanation = explanation
        self.consequence = consequence
        self.action = action
        self.context = context
        self.warnings = warnings
        self.isSelected = isSelected
        self.isBlockedBySafety = isBlockedBySafety
    }
}

public struct ScanReport: Codable, Sendable {
    public let timestamp: Date
    public let durationSeconds: Double
    public let metrics: DiskMetrics
    public let findings: [Finding]
    public let grayZoneNodes: [ScannedNode]
    public let fullDiskAccessGranted: Bool
    public let totalScannedFiles: Int

    public init(
        timestamp: Date = Date(),
        durationSeconds: Double,
        metrics: DiskMetrics,
        findings: [Finding],
        grayZoneNodes: [ScannedNode],
        fullDiskAccessGranted: Bool,
        totalScannedFiles: Int
    ) {
        self.timestamp = timestamp
        self.durationSeconds = durationSeconds
        self.metrics = metrics
        self.findings = findings
        self.grayZoneNodes = grayZoneNodes
        self.fullDiskAccessGranted = fullDiskAccessGranted
        self.totalScannedFiles = totalScannedFiles
    }

    public var totalReclaimableBytes: Int64 {
        findings.filter { !$0.isBlockedBySafety && $0.risk != .personal }
            .reduce(0) { $0 + $1.estimatedBytes }
    }

    public var safeReclaimableBytes: Int64 {
        findings.filter { !$0.isBlockedBySafety && $0.risk == .safe }
            .reduce(0) { $0 + $1.estimatedBytes }
    }
}

public struct CleanupItemResult: Codable, Sendable, Identifiable {
    public var id: String { findingId }
    public let findingId: String
    public let path: String
    public let action: ActionKind
    public let dryRun: Bool
    public let succeeded: Bool
    public let estimatedBytes: Int64
    public let message: String

    public init(
        findingId: String,
        path: String,
        action: ActionKind,
        dryRun: Bool,
        succeeded: Bool,
        estimatedBytes: Int64,
        message: String
    ) {
        self.findingId = findingId
        self.path = path
        self.action = action
        self.dryRun = dryRun
        self.succeeded = succeeded
        self.estimatedBytes = estimatedBytes
        self.message = message
    }
}

public struct AuditEntry: Codable, Sendable, Identifiable {
    public let id: String
    public let timestamp: Date
    public let dryRun: Bool
    public let path: String
    public let actionDescription: String
    public let risk: RiskLevel
    public let source: ClassificationSource
    public let estimatedBytes: Int64
    public let succeeded: Bool
    public let message: String

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        dryRun: Bool,
        path: String,
        actionDescription: String,
        risk: RiskLevel,
        source: ClassificationSource,
        estimatedBytes: Int64,
        succeeded: Bool,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.dryRun = dryRun
        self.path = path
        self.actionDescription = actionDescription
        self.risk = risk
        self.source = source
        self.estimatedBytes = estimatedBytes
        self.succeeded = succeeded
        self.message = message
    }
}

public enum ByteFormat {
    public static func string(_ bytes: Int64, approximate: Bool = false) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        let formatted = formatter.string(fromByteCount: max(0, bytes))
        return approximate ? "~\(formatted)" : formatted
    }
}
