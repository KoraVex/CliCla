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
        self.executor = ActionExecutor(safetyGuard: safetyGuard, auditLogger: auditLogger, ignoreStore: ignoreStore)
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

    /// A focused scan must not replace the monitor’s full-disk baseline.
    public func runCacheScan(token: ScanCancellationToken) async -> ScanReport {
        let start = CFAbsoluteTimeGetCurrent()
        let engine = RulesEngine(rules: DefaultRules.loadRules(cacheScan: true))
        let result = engine.evaluate(scannedNodes: [], scanner: scanner, enricher: enricher,
            openFiles: enricher.snapshotOpenFiles(), appsGraph: InstalledAppsGraph(),
            cachesOnly: true, cancellation: token)
        let ignored = ignoreStore.loadPaths()
        let findings = safetyGuard.enforce(on: result.findings)
            .filter { !ignoreStore.isIgnored($0.path, ignoredPaths: ignored) }
            .sorted { $0.estimatedBytes > $1.estimatedBytes }
        let metrics = metricsCollector.collectVolumeMetrics(includeSnapshots: false)
        let access = metricsCollector.hasFullDiskAccess()
        return ScanReport(durationSeconds: CFAbsoluteTimeGetCurrent() - start, metrics: metrics,
            findings: findings, grayZoneNodes: [], fullDiskAccessGranted: access,
            totalScannedFiles: result.measuredFiles, inaccessibleCount: max(result.readErrors, token.failureCount))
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
        if cancellationToken?.isCancelled == true {
            return ScanReport(durationSeconds: CFAbsoluteTimeGetCurrent() - start, metrics: metrics,
                              findings: [], grayZoneNodes: [], fullDiskAccessGranted: fdaGranted,
                              totalScannedFiles: scanStats.totalFiles)
        }
        await cacheStore.saveSnapshots(scanStats.nodes)

        onProgress?("Применяю детерминированные правила (0 токенов)...")
        let eval = rulesEngine.evaluate(
            scannedNodes: scanStats.nodes,
            scanner: scanner,
            enricher: enricher,
            openFiles: openFiles,
            appsGraph: appsGraph, cancellation: cancellationToken
        )

        if cancellationToken?.isCancelled == true {
            return ScanReport(durationSeconds: CFAbsoluteTimeGetCurrent() - start, metrics: metrics,
                findings: [], grayZoneNodes: [], fullDiskAccessGranted: fdaGranted,
                totalScannedFiles: scanStats.totalFiles)
        }
        var allFindings = eval.findings
        let system = metricsCollector.collectSystemFindings(scanner: scanner).map { raw in
            var item = raw
            if let previous = eval.findings.first(where: { $0.path == item.path }) {
                item.context = previous.context
                item.risk = max(item.risk, previous.risk)
            } else if let node = scanStats.nodes.first(where: { $0.path == item.path }) ?? scanner.measurePath(item.path) {
                item.context = enricher.enrich(node: node, openFiles: openFiles)
                if node.containsRepository || node.containsPrivateState || node.inaccessibleCount > 0 {
                    item.risk = .personal
                }
            }
            return item
        }
        let systemPaths = Set(system.map(\.path))
        allFindings.removeAll { systemPaths.contains($0.path) }
        allFindings.append(contentsOf: system)

        let ignoredPaths = ignoreStore.loadPaths()
        let grayNodes = eval.grayZoneNodes.filter {
            !systemPaths.contains($0.path) && !ignoreStore.isIgnored($0.path, ignoredPaths: ignoredPaths) && safetyGuard.isPathSafeToMutate($0.path).safe
        }

        // Enrich gray-zone nodes so PrivacySanitizer & AI know open FDs and git status
        var grayContexts: [String: EnrichmentContext] = [:]
        for node in grayNodes {
            grayContexts[node.path] = enricher.enrich(node: node, openFiles: openFiles)
        }

        // Optional AI classification on gray zone
        if let aiConfig, aiConfig.isEnabled, !grayNodes.isEmpty {
            onProgress?("Анализирую «серую зону» через AI (после PII-санитизации)...")
            let payload = sanitizer.buildPayload(nodes: grayNodes, contextsByPath: grayContexts)
            let nodesByPath = Dictionary(uniqueKeysWithValues: grayNodes.map { ($0.path, $0) })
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
            grayZoneNodes: grayNodes,
            grayContexts: grayContexts,
            fullDiskAccessGranted: fdaGranted,
            totalScannedFiles: scanStats.totalFiles,
            inaccessibleCount: max(scanStats.inaccessibleCount, cancellationToken?.failureCount ?? 0)
        )
    }

    public func previewAIPayload(for report: ScanReport) -> SanitizedPayload {
        let ignored = ignoreStore.loadPaths()
        let nodes = report.grayZoneNodes.filter { !ignoreStore.isIgnored($0.path, ignoredPaths: ignored) }
        return sanitizer.buildPayload(nodes: nodes, contextsByPath: report.grayContexts ?? [:])
    }
}
