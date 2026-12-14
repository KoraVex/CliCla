import Foundation

/// High-level coordinator tying all 6 CliCla stages together:
/// DiskScanner -> ContextEnricher -> RulesEngine -> PrivacySanitizer/AIAnalyzer -> SafetyGuard -> ActionExecutor.
public final class CliClaOrchestrator: Sendable {
    public let scanner: DiskScanner
    public let metricsCollector: SystemMetricsCollector
    public let enricher: ContextEnricher
    public let rulesEngine: RulesEngine
    public let sanitizer: PrivacySanitizer
    public let aiAnalyzer: AIAnalyzer
    public let safetyGuard: SafetyGuard
    public let executor: ActionExecutor
    public let cacheStore: ScanCacheStore
    public let auditLogger: AuditLogger
    public let ignoreStore: IgnoreListStore

    public init(
        scanner: DiskScanner = DiskScanner(),
        metricsCollector: SystemMetricsCollector = SystemMetricsCollector(),
        enricher: ContextEnricher = ContextEnricher(),
        rulesEngine: RulesEngine = RulesEngine(),
        sanitizer: PrivacySanitizer = PrivacySanitizer(),
        cacheStore: ScanCacheStore = ScanCacheStore(),
        safetyGuard: SafetyGuard = SafetyGuard(),
        auditLogger: AuditLogger = AuditLogger(),
        ignoreStore: IgnoreListStore = IgnoreListStore()
    ) {
        self.scanner = scanner
        self.metricsCollector = metricsCollector
        self.enricher = enricher
        self.rulesEngine = rulesEngine
        self.sanitizer = sanitizer
        self.cacheStore = cacheStore
        self.aiAnalyzer = AIAnalyzer(cacheStore: cacheStore)
        self.safetyGuard = safetyGuard
        self.auditLogger = auditLogger
        self.ignoreStore = ignoreStore
        self.executor = ActionExecutor(safetyGuard: safetyGuard, auditLogger: auditLogger)
    }

    public static var defaultScanRoots: [String] {
        let home = NSHomeDirectory()
        return [
            home,
            "\(home)/Library/Application Support",
            "\(home)/Library/Caches",
            "\(home)/Library/Developer",
            "\(home)/.cache"
        ]
    }

    public func runScan(
        roots: [String] = CliClaOrchestrator.defaultScanRoots,
        aiConfig: AIConfig? = nil,
        cancellationToken: ScanCancellationToken? = nil,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async -> ScanReport {
        let start = CFAbsoluteTimeGetCurrent()

        onProgress?("Параллельно собираю метрики APFS, сканирую диск и процессы...")
        async let metricsTask = Task.detached(priority: .userInitiated) { [metricsCollector] in
            (metricsCollector.collectVolumeMetrics(), metricsCollector.hasFullDiskAccess())
        }.value
        async let scanTask = Task.detached(priority: .userInitiated) { [scanner] in
            scanner.scanRoots(roots, cancellationToken: cancellationToken)
        }.value
        async let openFilesTask = Task.detached(priority: .userInitiated) { [enricher] in
            enricher.snapshotOpenFiles()
        }.value
        async let appsGraphTask = Task.detached(priority: .userInitiated) {
            InstalledAppsGraph.buildFromSystem()
        }.value

        let ((metrics, fdaGranted), scanStats, openFiles, appsGraph) = await (metricsTask, scanTask, openFilesTask, appsGraphTask)
        await cacheStore.saveSnapshots(scanStats.nodes)

        onProgress?("Применяю детерминированные правила (0 токенов)...")
        let eval = rulesEngine.evaluate(
            scannedNodes: scanStats.nodes,
            scanner: scanner,
            enricher: enricher,
            openFiles: openFiles,
            appsGraph: appsGraph
        )

        var allFindings = eval.findings
        allFindings.append(contentsOf: metricsCollector.collectSystemFindings(scanner: scanner))

        // Enrich gray-zone nodes so PrivacySanitizer & AI know open FDs and git status
        var grayContexts: [String: EnrichmentContext] = [:]
        for node in eval.grayZoneNodes {
            grayContexts[node.path] = enricher.enrich(node: node, openFiles: openFiles)
        }

        // Optional AI classification on gray zone
        if let aiConfig, aiConfig.isEnabled, !eval.grayZoneNodes.isEmpty {
            onProgress?("Анализирую «серую зону» через AI (после PII-санитизации)...")
            let payload = sanitizer.buildPayload(nodes: eval.grayZoneNodes, contextsByPath: grayContexts)
            let nodesByPath = Dictionary(uniqueKeysWithValues: eval.grayZoneNodes.map { ($0.path, $0) })
            if let aiFindings = try? await aiAnalyzer.classify(
                payload: payload,
                nodesByPath: nodesByPath,
                contextsByPath: grayContexts,
                config: aiConfig
            ) {
                allFindings.append(contentsOf: aiFindings)
            }
        }

        onProgress?("Проверяю инварианты SafetyGuard...")
        let ignoredPaths = ignoreStore.loadPaths()
        let guardedFindings = safetyGuard.enforce(on: allFindings)
            .filter { !ignoreStore.isIgnored($0.path, ignoredPaths: ignoredPaths) }
            .sorted {
                if $0.risk != $1.risk { return $0.risk < $1.risk }
                return $0.estimatedBytes > $1.estimatedBytes
            }

        let elapsed = CFAbsoluteTimeGetCurrent() - start
        return ScanReport(
            durationSeconds: elapsed,
            metrics: metrics,
            findings: guardedFindings,
            grayZoneNodes: eval.grayZoneNodes,
            fullDiskAccessGranted: fdaGranted,
            totalScannedFiles: scanStats.totalFiles
        )
    }

    public func previewAIPayload(for report: ScanReport) -> SanitizedPayload {
        let openFiles = enricher.snapshotOpenFiles()
        var contexts: [String: EnrichmentContext] = [:]
        for node in report.grayZoneNodes {
            contexts[node.path] = enricher.enrich(node: node, openFiles: openFiles)
        }
        return sanitizer.buildPayload(nodes: report.grayZoneNodes, contextsByPath: contexts)
    }
}
