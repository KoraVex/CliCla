import Foundation
import os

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
    /// Picked by hand on a screen that shows the user's own files.
    case userChoice = "user_choice"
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
    /// Apple Intelligence models; nil when none are installed or macOS does not tell.
    public let appleModelsBytes: Int64?

    public init(
        totalBytes: Int64,
        physicallyUsedBytes: Int64,
        availableBytes: Int64,
        importantAvailableBytes: Int64,
        purgeableBytes: Int64,
        localSnapshots: [String],
        hasCloneEstimateCaveat: Bool = false,
        appleModelsBytes: Int64? = nil
    ) {
        self.totalBytes = totalBytes
        self.physicallyUsedBytes = physicallyUsedBytes
        self.availableBytes = availableBytes
        self.importantAvailableBytes = importantAvailableBytes
        self.purgeableBytes = purgeableBytes
        self.localSnapshots = localSnapshots
        self.hasCloneEstimateCaveat = hasCloneEstimateCaveat
        self.appleModelsBytes = appleModelsBytes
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
    public let containsRepository: Bool
    /// Credentials or databases, backups and disk images.
    public let containsPrivateState: Bool
    /// The part of the above that is never removed even when picked by hand: keys, passwords, photo libraries, backups.
    public let containsSecrets: Bool
    public let inaccessibleCount: Int
    public let scannedIdentity: FileIdentity?
    public let hasHardlinksDeduplicated: Bool
    /// The latest change of the folder or anything inside it.
    public let newestChange: Date?

    public init(
        path: String,
        name: String,
        allocatedBytes: Int64,
        fileCount: Int,
        directoryCount: Int,
        isDirectory: Bool,
        lastModified: Date,
        topChildrenNames: [String] = [],
        hasHardlinksDeduplicated: Bool = false,
        containsRepository: Bool = false,
        containsPrivateState: Bool = false,
        containsSecrets: Bool = false,
        inaccessibleCount: Int = 0,
        newestChange: Date? = nil
    ) {
        self.newestChange = newestChange
        self.path = path
        self.name = name
        self.allocatedBytes = allocatedBytes
        self.fileCount = fileCount
        self.directoryCount = directoryCount
        self.isDirectory = isDirectory
        self.lastModified = lastModified
        self.topChildrenNames = topChildrenNames
        self.containsRepository = containsRepository
        self.containsPrivateState = containsPrivateState
        self.containsSecrets = containsSecrets
        self.inaccessibleCount = inaccessibleCount
        self.scannedIdentity = FileIdentity(path: path)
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
    public var context: EnrichmentContext
    public var warnings: [String]
    public var isSelected: Bool
    public let scannedIdentity: FileIdentity?
    var previewDigest: String?
    public var isBlockedBySafety: Bool
    /// nil when the question does not apply: safe caches, personal data and commands of other programs.
    public var freshness: Freshness?

    public func lies(inside folders: Set<String>) -> Bool {
        var parent = (path as NSString).deletingLastPathComponent
        while !parent.isEmpty, parent != "/" {
            if folders.contains(parent) { return true }
            parent = (parent as NSString).deletingLastPathComponent
        }
        return false
    }

    /// "Select all" takes what is safe or clearly outdated. Anything current or unclear is chosen one by one.
    public var allowsBulkSelection: Bool {
        guard !isBlockedBySafety, source != .aiEstimate else { return false }
        return risk == .safe || (risk == .review && action == .moveToTrash && freshness?.state == .outdated)
    }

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
        self.scannedIdentity = FileIdentity(path: path)
        self.isBlockedBySafety = isBlockedBySafety
    }
}

public struct ScanReport: Codable, Sendable {
    public let timestamp: Date
    public let durationSeconds: Double
    public let metrics: DiskMetrics
    public let findings: [Finding]
    public let grayContexts: [String: EnrichmentContext]?
    public let grayZoneNodes: [ScannedNode]
    public let fullDiskAccessGranted: Bool
    public let inaccessibleCount: Int?
    public let totalScannedFiles: Int

    public init(
        timestamp: Date = Date(),
        durationSeconds: Double,
        metrics: DiskMetrics,
        findings: [Finding],
        grayZoneNodes: [ScannedNode],
        grayContexts: [String: EnrichmentContext]? = nil,
        fullDiskAccessGranted: Bool,
        totalScannedFiles: Int,
        inaccessibleCount: Int = 0
    ) {
        self.timestamp = timestamp
        self.durationSeconds = durationSeconds
        self.metrics = metrics
        self.findings = findings
        self.grayContexts = grayContexts
        self.grayZoneNodes = grayZoneNodes
        self.fullDiskAccessGranted = fullDiskAccessGranted
        self.inaccessibleCount = inaccessibleCount
        self.totalScannedFiles = totalScannedFiles
    }

    public var totalReclaimableBytes: Int64 {
        findings.filter { !$0.isBlockedBySafety && $0.risk != .personal }
            .estimatedFootprint
    }

    public var safeReclaimableBytes: Int64 {
        findings.filter { !$0.isBlockedBySafety && $0.risk == .safe }
            .estimatedFootprint
    }
}

public struct CleanupItemResult: Codable, Sendable, Identifiable {
    public internal(set) var receipt: TrashReceipt?
    private enum CodingKeys: String, CodingKey {
        case findingId, path, action, dryRun, succeeded, estimatedBytes, observedDelta, message
    }
    public var id: String { findingId }
    public let findingId: String
    public let path: String
    public let action: ActionKind
    public let dryRun: Bool
    public let succeeded: Bool
    public let estimatedBytes: Int64
    public let observedDelta: Int64?
    public let message: String

    public init(
        findingId: String,
        path: String,
        action: ActionKind,
        dryRun: Bool,
        succeeded: Bool,
        estimatedBytes: Int64,
        message: String,
        observedDelta: Int64? = nil
    ) {
        self.findingId = findingId
        self.path = path
        self.action = action
        self.dryRun = dryRun
        self.succeeded = succeeded
        self.estimatedBytes = estimatedBytes
        self.observedDelta = observedDelta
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
    public let observedDelta: Int64?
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
        message: String,
        observedDelta: Int64? = nil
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
        self.observedDelta = observedDelta
        self.message = message
    }
}

public extension Array where Element == Finding {
    /// Items that no other item takes to the Trash together with its folder.
    var withoutNested: [Finding] {
        let folders = Set(filter { $0.action == .moveToTrash }.map(\.path))
        return filter { !$0.lies(inside: folders) }
    }

    /// Count a selected subtree once. Separate trees can still share APFS extents.
    var estimatedFootprint: Int64 {
        let sizes = Dictionary(map { ($0.path, $0.estimatedBytes) }, uniquingKeysWith: Swift.max)
        return sizes.reduce(into: Int64(0)) { sum, pair in
            var ancestor = (pair.key as NSString).deletingLastPathComponent
            while !ancestor.isEmpty && ancestor != "/" {
                if sizes[ancestor] != nil { return }
                ancestor = (ancestor as NSString).deletingLastPathComponent
            }
            sum += pair.value
        }
    }
}

public enum ByteFormat {
    private static let english = OSAllocatedUnfairLock<Bool?>(initialState: nil)
    private static let units = [("ТБ", "TB"), ("ГБ", "GB"), ("МБ", "MB"), ("КБ", "KB"), ("Б", "B")]

    /// The app has its own language setting. nil keeps the system units.
    public static func useEnglishUnits(_ value: Bool?) { english.withLock { $0 = value } }

    static func localized(_ text: String, english: Bool?) -> String {
        guard let english else { return text }
        for (ru, en) in units where text.hasSuffix(english ? ru : en) {
            return text.dropLast((english ? ru : en).count) + (english ? en : ru)
        }
        return text
    }

    public static func delta(_ bytes: Int64) -> String {
        let sign = bytes < 0 ? "−" : bytes > 0 ? "+" : ""
        return sign + string(Int64(clamping: bytes.magnitude))
    }

    public static func string(_ bytes: Int64, approximate: Bool = false) -> String {
        let language = english.withLock { $0 }
        // The formatter spells small values out in the system language: "0 bytes".
        if let language, bytes < 1000 {
            return "\(approximate ? "~" : "")\(max(0, bytes)) \(language ? "B" : "Б")"
        }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false // "0", not "Zero bytes"
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        let formatted = localized(formatter.string(fromByteCount: max(0, bytes)), english: language)
        return approximate ? "~\(formatted)" : formatted
    }
}
