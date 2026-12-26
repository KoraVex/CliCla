import Foundation

/// Deterministic classification engine (0 LLM tokens).
/// Evaluates built-in/custom JSON rules, Downloads installers, empty directories,
/// and `InstalledAppsGraph`-verified leftovers. Everything large and unmatched
/// flows into the "gray zone" for optional AI triage.
public final class RulesEngine: Sendable {
    private let includeCompiler: Bool
    public let rules: [CleanupRule]
    public let grayZoneThresholdBytes: Int64

    public init(
        rules: [CleanupRule] = DefaultRules.loadRules(),
        includeCompiler: Bool = false,
        grayZoneThresholdBytes: Int64 = 50 * 1024 * 1024 // 50 MB
    ) {
        self.includeCompiler = includeCompiler
        self.rules = rules
        self.grayZoneThresholdBytes = grayZoneThresholdBytes
    }

    public struct EvaluationOutput: Sendable {
        public let findings: [Finding]
        var measuredFiles = 0
        var readErrors = 0
        public let grayZoneNodes: [ScannedNode]
    }

    /// Every fixed path the rules will ask about, so that the main pass can measure it on the way.
    func fixedPaths(home: String = NSHomeDirectory()) -> Set<String> {
        Set(rules.map { home + "/" + $0.relativePath })
    }

    private static func isUnknownCache(_ node: ScannedNode, home: String) -> Bool {
        let parent = (node.path as NSString).deletingLastPathComponent
        let name = node.name.lowercased()
        return (parent == home + "/Library/Caches" || parent == home + "/.cache")
            && !name.hasPrefix("com.apple.") && !name.hasPrefix("com.clicla.")
            && !["shipit", "updater", "sparkle"].contains(where: name.contains)
    }

    public func evaluate(
        scannedNodes: [ScannedNode],
        measured: [String: ScannedNode] = [:],
        scanner: DiskScanner,
        enricher: ContextEnricher,
        openFiles: ContextEnricher.OpenFilesSnapshot,
        appsGraph: InstalledAppsGraph,
        home: String = NSHomeDirectory(),
        cachesOnly: Bool = false, cancellation: ScanCancellationToken? = nil
    ) -> EvaluationOutput {
        var findings: [Finding] = []
        var matchedPaths = Set<String>()
        let scannedByPath = Dictionary(scannedNodes.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
            .merging(measured) { first, _ in first }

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
        let leaves = Set(CacheCatalog.rules.map(\.relativePath)).union([
            ".npm/_npx", ".npm/_cacache", "Library/Caches/pip", "Library/Caches/uv",
            "Library/Application Support/Claude/Cache.noindex", "Library/Caches/go-build"
        ])
        let paths = Set(rules.map(\.relativePath))
        let media = CacheCatalog.telegramMedia(home: home)
        let protectedPaths = Set(media.map(\.relativePath))
        let discovered = (CacheCatalog.networkCaches(home: home) + CacheCatalog.jetBrainsCaches(home: home)
            + GoBuildCache.discover(home: home) + (cachesOnly ? [] : CacheCatalog.electronUpdaters(home: home))).filter { rule in
            !paths.contains(rule.relativePath) && !paths.contains(where: {
                rule.relativePath.hasPrefix($0 + "/") || $0.hasPrefix(rule.relativePath + "/")
            })
        } + media
        let immutableRules = (cachesOnly ? rules.filter { leaves.contains($0.relativePath) } : rules)
            .filter { !protectedPaths.contains($0.relativePath) } + discovered
        let reserved = rules.filter { $0.risk == .personal }.map { $0.relativePath.lowercased() }
        var targets = immutableRules.compactMap { rule -> (CleanupRule, String)? in
            guard CacheCatalog.isAtItsPlace(rule.relativePath, home: home) else { return nil }
            return (rule, (home as NSString).appendingPathComponent(rule.relativePath))
        }
        if (includeCompiler || cachesOnly), home == NSHomeDirectory(), let compiler = CacheCatalog.compilerCache() { targets.append(compiler) }
        if includeCompiler || cachesOnly, home == NSHomeDirectory() { targets += MetalShaderCache.discover() }
        let jobs = targets
        DispatchQueue.concurrentPerform(iterations: jobs.count) { idx in
            let (rule, fullPath) = jobs[idx]
            guard cancellation?.isCancelled != true else { return }
            if cachesOnly || leaves.contains(rule.relativePath) {
                guard CacheCatalog.isDirectory(fullPath) else { return }
            }
            if rule.id.hasPrefix("go.embedded.") && !GoBuildCache.valid(fullPath) { return }
            let node = scannedByPath[fullPath] ?? scanner.measurePath(fullPath, token: cancellation)
            guard let node else { return }
            collectedHits.append((rule, node))
        }

        // Xcode checks packages out as Git repositories. They stay, and the build next to them is offered on its own.
        let derivedData = home + "/" + ContentPolicy.derivedData
        var hits: [(CleanupRule, ScannedNode)] = []
        for (rule, node) in collectedHits.items {
            guard node.path == derivedData, node.containsRepository else { hits.append((rule, node)); continue }
            matchedPaths.insert(node.path)
            for relative in ContentPolicy.xcodeBuildFolders(home: home) {
                guard cancellation?.isCancelled != true,
                      let part = scanner.measurePath(home + "/" + relative, token: cancellation) else { continue }
                let name = relative.dropFirst(ContentPolicy.derivedData.count + 1).replacingOccurrences(of: "/", with: " · ")
                hits.append((CleanupRule(id: rule.id + "." + relative, relativePath: relative,
                    displayName: rule.displayName + " · " + name, category: rule.category, risk: rule.risk,
                    explanation: rule.explanation, consequence: rule.consequence,
                    preferDirectUnlink: rule.preferDirectUnlink, minBytes: rule.minBytes), part))
            }
        }

        for (rule, node) in hits {
            guard node.allocatedBytes >= rule.minBytes else { continue }
            matchedPaths.insert(node.path)
            if cancellation?.isCancelled == true { break }
            let ctx = enricher.enrich(node: node, openFiles: openFiles)
            let relative = rule.relativePath.lowercased()
            let overlapsProtection = rule.risk != .personal && reserved.contains {
                relative == $0 || relative.hasPrefix($0 + "/") || $0.hasPrefix(relative + "/")
            }
            let busyBrowser = rule.relativePath == CacheCatalog.safari &&
                (!ctx.openByProcesses.isEmpty || !CacheCatalog.browserReady(node.path))
            let offlineMusic = rule.relativePath == CacheCatalog.spotify && CacheCatalog.spotifyHasDownloads(home: home)
            let protected = busyBrowser || offlineMusic || overlapsProtection
                || ContentPolicy.refusal(node, source: .deterministicRule, home: home) != nil
            let risk: RiskLevel = protected ? .personal :
                (openFiles.openPaths.isEmpty ? max(rule.risk, .review) : rule.risk)
            let action: ActionKind = rule.preferDirectUnlink && !cachesOnly && !leaves.contains(rule.relativePath) ? .directUnlink : .moveToTrash
            findings.append(
                Finding(
                    path: node.path,
                    displayName: rule.displayName,
                    category: rule.category,
                    estimatedBytes: node.allocatedBytes,
                    isApproximateSize: node.hasHardlinksDeduplicated,
                    risk: risk,
                    source: .deterministicRule,
                    explanation: CacheCatalog.updateStatus(rule: rule, path: node.path) ?? rule.explanation,
                    consequence: rule.consequence,
                    action: action,
                    context: ctx,
                    warnings: busyBrowser ? ["Safari запущен или формат кэша не подтверждён. Закройте браузер и повторите проверку."] :
                        offlineMusic ? ["В Spotify есть загрузки для работы без сети. Очистка может удалить и их."] : protected ? ["Найдены признаки личных данных, репозитория или неполного обхода."] : [],
                    isSelected: risk == .safe
                ).matchingSnapshot(node.scannedIdentity)
            )
        }

        if cachesOnly || cancellation?.isCancelled == true {
            return EvaluationOutput(findings: findings, measuredFiles: collectedHits.items.reduce(0) { $0 + $1.1.fileCount },
                readErrors: collectedHits.items.reduce(0) { $0 + $1.1.inaccessibleCount }, grayZoneNodes: [])
        }

        // 2. Review disk images in Downloads without assuming ownership or age (.dmg, .pkg, .iso, .apk)
        let downloadsPath = "\(home)/Downloads"
        let installerExts: Set<String> = ["dmg", "pkg", "iso", "apk"]
        if let items = try? FileManager.default.contentsOfDirectory(atPath: downloadsPath) {
            for item in items {
                let ext = (item as NSString).pathExtension.lowercased()
                guard installerExts.contains(ext) else { continue }
                let fullPath = (downloadsPath as NSString).appendingPathComponent(item)
                guard !matchedPaths.contains(fullPath),
                      let node = scanner.measurePath(fullPath, token: cancellation),
                      !node.isDirectory, node.allocatedBytes >= 5 * 1024 * 1024 else { continue }
                matchedPaths.insert(fullPath)
                let ctx = enricher.enrich(node: node, openFiles: openFiles)
                findings.append(
                    Finding(
                        path: fullPath,
                        displayName: item,
                        category: "Установщики в Загрузках",
                        estimatedBytes: node.allocatedBytes,
                        risk: .review,
                        source: .deterministicRule,
                        explanation: "Возможный установщик или личный образ (.\(ext)) в папке Загрузки.",
                        consequence: "Проверьте содержимое и наличие другой копии перед переносом в Корзину.",
                        action: .moveToTrash,
                        context: ctx,
                        isSelected: false
                    ).matchingSnapshot(node.scannedIdentity)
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
                       LaunchAgentsManager.isMissing(prog) {
                        matchedPaths.insert(fullPath)
                        findings.append(
                            Finding(
                                path: fullPath,
                                displayName: "Битый LaunchAgent: \(label)",
                                category: "Остатки удалённых программ",
                                estimatedBytes: 4096,
                                risk: .review,
                                source: .leftoverGraph,
                                explanation: "Фоновый агент ссылается на отсутствующий файл: \(prog).",
                                consequence: "Агент будет корректно выгружен через `launchctl bootout` и перенесён в Корзину.",
                                action: .launchdBootoutAndTrash(label: label, plistPath: fullPath),
                                isSelected: false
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

            // Personal user directories -> never auto-clean, never send to cloud AI
            if personalRoots.contains(where: { node.path == $0 || node.path.hasPrefix($0 + "/") }) {
                continue
            }

            // Absence from the installed-app graph is never proof of disposal.
            let unknownOwner = node.path.hasPrefix(appSupportPrefix)
                && !appsGraph.isLikelyInstalled(folderName: node.name)
            let sensitive = node.containsPrivateState || node.containsRepository || node.inaccessibleCount > 0
                || DefaultRules.retiredPaths.contains { node.path == home + "/" + $0 }
            if node.isDirectory && ((unknownOwner && node.allocatedBytes >= 5 * 1024 * 1024)
                || (sensitive && node.allocatedBytes >= grayZoneThresholdBytes)) {
                let reason = sensitive
                    ? "Здесь могут быть ваши данные или проекты, либо часть папки не удалось прочитать."
                    : "Не удалось определить, какой программе принадлежат эти данные. Возможно, они ещё нужны."
                findings.append(Finding(
                    path: node.path, displayName: node.name, category: "Защищённые данные",
                    estimatedBytes: node.allocatedBytes, isApproximateSize: node.hasHardlinksDeduplicated,
                    risk: .personal, source: .deterministicRule, explanation: reason,
                    consequence: "При удалении данные могут потеряться, поэтому CliCla их не трогает.",
                    action: .moveToTrash, context: enricher.enrich(node: node, openFiles: openFiles),
                    isBlockedBySafety: true))
                continue
            }

            // Apps must be able to rebuild what they keep in Caches. That is a reason to show it, not to preselect it.
            if node.isDirectory && node.allocatedBytes >= grayZoneThresholdBytes && Self.isUnknownCache(node, home: home) {
                findings.append(Finding(
                    path: node.path, displayName: node.name, category: "Кэши приложений",
                    estimatedBytes: node.allocatedBytes, isApproximateSize: node.hasHardlinksDeduplicated,
                    risk: .review, source: .deterministicRule,
                    explanation: "Папка лежит среди кэшей, но CliCla не знает её формат.",
                    consequence: "Проверьте содержимое. Скачанное или собранное программой придётся получать заново.",
                    action: .moveToTrash, context: enricher.enrich(node: node, openFiles: openFiles)
                ).matchingSnapshot(node.scannedIdentity))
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
