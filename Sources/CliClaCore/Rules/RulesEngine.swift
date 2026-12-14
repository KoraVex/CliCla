import Foundation

/// Deterministic classification engine (0 LLM tokens).
/// Evaluates built-in/custom JSON rules, Downloads installers, empty directories,
/// and `InstalledAppsGraph`-verified leftovers. Everything large and unmatched
/// flows into the "gray zone" for optional AI triage.
public final class RulesEngine: Sendable {
    public let rules: [CleanupRule]
    public let grayZoneThresholdBytes: Int64

    public init(
        rules: [CleanupRule] = DefaultRules.loadRules(),
        grayZoneThresholdBytes: Int64 = 50 * 1024 * 1024 // 50 MB
    ) {
        self.rules = rules
        self.grayZoneThresholdBytes = grayZoneThresholdBytes
    }

    public struct EvaluationOutput: Sendable {
        public let findings: [Finding]
        public let grayZoneNodes: [ScannedNode]
    }

    public func evaluate(
        scannedNodes: [ScannedNode],
        scanner: DiskScanner,
        enricher: ContextEnricher,
        openFiles: ContextEnricher.OpenFilesSnapshot,
        appsGraph: InstalledAppsGraph
    ) -> EvaluationOutput {
        let home = NSHomeDirectory()
        var findings: [Finding] = []
        var matchedPaths = Set<String>()
        let scannedByPath = Dictionary(scannedNodes.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })

        // 1. Evaluate explicit deterministic rules (reuse scannedByPath cache, parallelize misses)
        final class LockedRuleHits: @unchecked Sendable {
            private let lock = NSLock()
            var items: [(CleanupRule, ScannedNode)] = []
            func append(_ pair: (CleanupRule, ScannedNode)) {
                lock.lock()
                items.append(pair)
                lock.unlock()
            }
        }
        let collectedHits = LockedRuleHits()
        let immutableRules = rules
        DispatchQueue.concurrentPerform(iterations: immutableRules.count) { idx in
            let rule = immutableRules[idx]
            let fullPath = (home as NSString).appendingPathComponent(rule.relativePath)
            let node = scannedByPath[fullPath] ?? scanner.measurePath(fullPath)
            guard let node, node.allocatedBytes >= rule.minBytes else { return }
            collectedHits.append((rule, node))
        }

        for (rule, node) in collectedHits.items {
            matchedPaths.insert(node.path)
            let ctx = enricher.enrich(node: node, openFiles: openFiles)
            let action: ActionKind = rule.preferDirectUnlink ? .directUnlink : .moveToTrash
            findings.append(
                Finding(
                    path: node.path,
                    displayName: rule.displayName,
                    category: rule.category,
                    estimatedBytes: node.allocatedBytes,
                    isApproximateSize: node.hasHardlinksDeduplicated,
                    risk: rule.risk,
                    source: .deterministicRule,
                    explanation: rule.explanation,
                    consequence: rule.consequence,
                    action: action,
                    context: ctx,
                    isSelected: rule.risk == .safe
                )
            )
        }

        // 2. Scan ~/Downloads for old disk image installers (.dmg, .pkg, .iso, .apk)
        let downloadsPath = "\(home)/Downloads"
        let installerExts: Set<String> = ["dmg", "pkg", "iso", "apk"]
        if let items = try? FileManager.default.contentsOfDirectory(atPath: downloadsPath) {
            for item in items {
                let ext = (item as NSString).pathExtension.lowercased()
                guard installerExts.contains(ext) else { continue }
                let fullPath = (downloadsPath as NSString).appendingPathComponent(item)
                guard !matchedPaths.contains(fullPath),
                      let node = scanner.measurePath(fullPath),
                      node.allocatedBytes >= 5 * 1024 * 1024 else { continue }
                matchedPaths.insert(fullPath)
                let ctx = enricher.enrich(node: node, openFiles: openFiles)
                findings.append(
                    Finding(
                        path: fullPath,
                        displayName: item,
                        category: "Установщики в Загрузках",
                        estimatedBytes: node.allocatedBytes,
                        risk: .safe,
                        source: .deterministicRule,
                        explanation: "Скачанный установочный образ (.\(ext)) в папке Загрузки.",
                        consequence: "Установленное приложение не пострадает; сам установщик уйдёт в Корзину.",
                        action: .moveToTrash,
                        context: ctx,
                        isSelected: true
                    )
                )
            }
        }

        // 3. Scan ~/Library/LaunchAgents for orphaned agents
        let launchAgentsDir = "\(home)/Library/LaunchAgents"
        if let plists = try? FileManager.default.contentsOfDirectory(atPath: launchAgentsDir) {
            for plist in plists where plist.hasSuffix(".plist") {
                let fullPath = (launchAgentsDir as NSString).appendingPathComponent(plist)
                if let dict = NSDictionary(contentsOfFile: fullPath),
                   let label = dict["Label"] as? String {
                    let programPath: String? = (dict["Program"] as? String)
                        ?? (dict["ProgramArguments"] as? [String])?.first
                    if let prog = programPath,
                       !prog.isEmpty,
                       !FileManager.default.fileExists(atPath: prog) {
                        matchedPaths.insert(fullPath)
                        findings.append(
                            Finding(
                                path: fullPath,
                                displayName: "Битый LaunchAgent: \(label)",
                                category: "Остатки удалённых программ",
                                estimatedBytes: 4096,
                                risk: .safe,
                                source: .leftoverGraph,
                                explanation: "Фоновый агент ссылается на отсутствующий файл: \(prog).",
                                consequence: "Агент будет корректно выгружен через `launchctl bootout` и перенесён в Корзину.",
                                action: .launchdBootoutAndTrash(label: label, plistPath: fullPath),
                                isSelected: true
                            )
                        )
                    }
                }
            }
        }

        // 4. Evaluate scanned nodes for leftovers, empty folders, or gray zone
        let appSupportPrefix = "\(home)/Library/Application Support/"
        let personalRoots = [
            "\(home)/Desktop",
            "\(home)/Documents",
            "\(home)/Pictures",
            "\(home)/Movies",
            "\(home)/Music",
            "\(home)/Downloads"
        ]

        var grayZone: [ScannedNode] = []

        for node in scannedNodes {
            if matchedPaths.contains(node.path) { continue }
            // Skip parent directories that already contain matched child rules to prevent double-counting
            if matchedPaths.contains(where: { $0.hasPrefix(node.path + "/") }) { continue }

            // Check leftover in ~/Library/Application Support using InstalledAppsGraph
            if node.path.hasPrefix(appSupportPrefix) && node.isDirectory {
                if !appsGraph.isLikelyInstalled(folderName: node.name) && node.allocatedBytes >= 5 * 1024 * 1024 {
                    let ctx = enricher.enrich(node: node, openFiles: openFiles)
                    // Cap leftover graph matches at Risk B unless empty, so user always confirms!
                    let risk: RiskLevel = ctx.isEmptyDirectory ? .safe : .review
                    findings.append(
                        Finding(
                            path: node.path,
                            displayName: "Возможный остаток: \(node.name)",
                            category: "Остатки удалённых программ",
                            estimatedBytes: node.allocatedBytes,
                            isApproximateSize: node.hasHardlinksDeduplicated,
                            risk: risk,
                            source: .leftoverGraph,
                            explanation: "Папка в Application Support не связана ни с одним найденным приложением, CLI-бинарником или Homebrew-пакетом.",
                            consequence: "Будет перенесена в Корзину (можно восстановить).",
                            action: .moveToTrash,
                            context: ctx,
                            isSelected: false
                        )
                    )
                    matchedPaths.insert(node.path)
                    continue
                }
            }

            // Personal user directories -> never auto-clean, never send to cloud AI
            if personalRoots.contains(where: { node.path == $0 || node.path.hasPrefix($0 + "/") }) {
                continue
            }

            // Unmatched large directory -> Gray Zone for PrivacySanitizer + AIAnalyzer
            if node.isDirectory && node.allocatedBytes >= grayZoneThresholdBytes {
                grayZone.append(node)
            }
        }

        findings.sort { $0.estimatedBytes > $1.estimatedBytes }
        grayZone.sort { $0.allocatedBytes > $1.allocatedBytes }

        return EvaluationOutput(findings: findings, grayZoneNodes: grayZone)
    }
}
