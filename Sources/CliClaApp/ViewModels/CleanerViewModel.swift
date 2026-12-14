import Foundation
import SwiftUI
import AppKit
import ServiceManagement
import CliClaCore

public enum CleanReminderCadence: String, Codable, Sendable, CaseIterable, Identifiable {
    case off = "off"
    case weekly = "weekly"
    case biweekly = "biweekly"
    case monthly = "monthly"

    public var id: String { rawValue }
    public var intervalDays: Int {
        switch self {
        case .off: return 0
        case .weekly: return 7
        case .biweekly: return 14
        case .monthly: return 30
        }
    }
}

public enum SidebarSection: String, CaseIterable, Identifiable {
    case overview = "Обзор"
    case safe = "Группа A — Безопасно"
    case review = "Группа B — Проверить"
    case personal = "Группа C — Личное"
    case grayZone = "Серая зона"
    case spaceLens = "Space Lens"
    case largeFiles = "Крупные файлы"
    case duplicates = "Дубликаты"
    case projectArtifacts = "Сборки проектов"
    case aiModels = "AI-модели"
    case vmImages = "Виртуальные машины"
    case uninstaller = "Деинсталлятор"
    case launchAgents = "Автозагрузка"
    case monitor = "Монитор роста"
    case auditLog = "Журнал"
    case settings = "Настройки"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.bottom.50percent"
        case .safe: return "checkmark.shield.fill"
        case .review: return "exclamationmark.triangle.fill"
        case .personal: return "lock.shield.fill"
        case .grayZone: return "sparkles"
        case .spaceLens: return "circle.hexagongrid"
        case .largeFiles: return "doc.badge.clock"
        case .duplicates: return "doc.on.doc"
        case .projectArtifacts: return "hammer.fill"
        case .aiModels: return "cpu"
        case .vmImages: return "desktopcomputer"
        case .uninstaller: return "app.badge.checkmark"
        case .launchAgents: return "bolt.badge.checkmark"
        case .monitor: return "waveform.path.ecg"
        case .auditLog: return "clock.arrow.circlepath"
        case .settings: return "slider.horizontal.3"
        }
    }
}

@MainActor
@Observable
public final class CleanerViewModel {
    public var selectedSection: SidebarSection = .overview
    public var isScanning: Bool = false
    public var isAnalyzingAI: Bool = false
    public var isCleaning: Bool = false
    public var statusMessage: String = "Готов к аудиту диска"
    public var errorBanner: String?

    public var report: ScanReport?
    public var findings: [Finding] = []
    public var lastCleanupResults: [CleanupItemResult] = []
    public var auditHistory: [AuditEntry] = []

    public var isDryRun: Bool = true
    public var showPayloadInspector: Bool = false
    public var currentPayload: SanitizedPayload?
    public var showConfirmRealClean: Bool = false
    public var copiedScriptToast: Bool = false

    public var aiConfig: AIConfig {
        didSet { saveAIConfig() }
    }
    public var language: AppLanguage {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: Self.languageKey) }
    }

    // v1.1 - v1.7: Uninstaller, LaunchAgents, Monitor, Dual Updater, Large Files, Project Artifacts, Space Lens, Duplicates, AI Models
    public var installedApps: [InstalledAppRecord] = []
    public var isScanningApps: Bool = false
    public var largeFiles: [LargeFileRecord] = []
    public var isScanningLargeFiles: Bool = false
    public var largeFileMinMB: Int = 50
    public var projectArtifacts: [ProjectArtifactRecord] = []
    public var isScanningProjects: Bool = false
    public var spaceLensPath: String = NSHomeDirectory()
    public var spaceLensEntries: [SpaceLensEntry] = []
    public var isScanningSpaceLens: Bool = false
    public var duplicateGroups: [DuplicateGroup] = []
    public var isScanningDuplicates: Bool = false
    public var localAIModels: [LocalAIModelRecord] = []
    public var isScanningAIModels: Bool = false
    public var vmImages: [VMImageRecord] = []
    public var isScanningVMs: Bool = false
    public var ignoredPaths: [String] = []
    public var trashSizeBytes: Int64 = 0
    public var reminderCadence: CleanReminderCadence {
        didSet { UserDefaults.standard.set(reminderCadence.rawValue, forKey: Self.reminderCadenceKey) }
    }
    public var launchAgents: [LaunchAgentItem] = []
    public var launchAtLogin: Bool = false
    public var rulesExportMessage: String?

    public var showUpdateSheet: Bool = false
    public var sourceRepoPath: String {
        didSet { UserDefaults.standard.set(sourceRepoPath, forKey: Self.sourceRepoPathKey) }
    }
    public var githubRepoSlug: String {
        didSet { UserDefaults.standard.set(githubRepoSlug, forKey: Self.githubRepoSlugKey) }
    }
    public var localRepoCheck: LocalRepoCheckResult?
    public var githubUpdateStatus: GitHubUpdateStatus?
    public var isCheckingUpdates: Bool = false
    public var isUpdatingApp: Bool = false
    public var updateLogOutput: String = ""

    public var monitorSettings: MonitorSettings {
        didSet {
            saveMonitorSettings()
            Task { await restartMonitor() }
        }
    }
    public var recentGrowthDeltas: [FolderGrowthDelta] = []
    public var monitorAlerts: [MonitorAlert] = []
    public var isCheckingGrowth: Bool = false

    private let orchestrator = CliClaOrchestrator()
    private let uninstaller = AppUninstaller()
    private let largeFilesScanner = LargeFilesScanner()
    private let projectArtifactsScanner = ProjectArtifactsScanner()
    private let spaceLensScanner = SpaceLensScanner()
    private let duplicatesScanner = DuplicatesScanner()
    private let aiModelsScanner = LocalAIModelsScanner()
    private let vmImagesScanner = VMImagesScanner()
    private let launchAgentsManager = LaunchAgentsManager()
    private var activeScanCancellation: ScanCancellationToken?
    private static let reminderCadenceKey = "clicla.reminderCadence.v1"
    private static let lastReminderDateKey = "clicla.lastReminderDate.v1"
    private let localRepoUpdater = LocalRepoUpdater()
    private let githubUpdater = GitHubReleaseUpdater()
    private let diskMonitor: DiskMonitor
    private static let aiConfigKey = "clicla.aiConfig.v1"
    private static let monitorSettingsKey = "clicla.monitorSettings.v1"
    private static let languageKey = "clicla.language.v1"
    private static let sourceRepoPathKey = "clicla.sourceRepoPath.v1"
    private static let githubRepoSlugKey = "clicla.githubRepoSlug.v1"

    public init() {
        self.diskMonitor = DiskMonitor(cacheStore: orchestrator.cacheStore)
        self.sourceRepoPath = UserDefaults.standard.string(forKey: Self.sourceRepoPathKey) ?? ""
        let savedSlug = UserDefaults.standard.string(forKey: Self.githubRepoSlugKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.githubRepoSlug = savedSlug.isEmpty ? GitHubReleaseUpdater.defaultRepoSlug : savedSlug
        if let rawCadence = UserDefaults.standard.string(forKey: Self.reminderCadenceKey),
           let savedCadence = CleanReminderCadence(rawValue: rawCadence) {
            self.reminderCadence = savedCadence
        } else {
            self.reminderCadence = .off
        }
        self.ignoredPaths = orchestrator.ignoreStore.loadPaths()
        if let raw = UserDefaults.standard.string(forKey: Self.languageKey),
           let savedLang = AppLanguage(rawValue: raw) {
            self.language = savedLang
        } else {
            self.language = .ru
        }
        if Bundle.main.bundleIdentifier != nil {
            self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
        if let data = UserDefaults.standard.data(forKey: Self.aiConfigKey),
           let decoded = try? JSONDecoder().decode(AIConfig.self, from: data) {
            self.aiConfig = decoded
        } else {
            self.aiConfig = AIConfig()
        }
        if let data = UserDefaults.standard.data(forKey: Self.monitorSettingsKey),
           let decoded = try? JSONDecoder().decode(MonitorSettings.self, from: data) {
            self.monitorSettings = decoded
        } else {
            self.monitorSettings = MonitorSettings()
        }
    }

    public func startMonitorIfEnabled() async {
        NativeNotifier.requestPermissionIfBundled()
        await restartMonitor()
    }

    public func restartMonitor() async {
        let settings = monitorSettings
        await diskMonitor.start(settings: settings) { [weak self] alert in
            NativeNotifier.sendDiskAlert(title: "CliCla — Место на диске", body: alert.summary)
            Task { @MainActor in
                self?.monitorAlerts.insert(alert, at: 0)
                self?.recentGrowthDeltas = alert.topGrowers
            }
        }
    }

    public func refreshLaunchAgents() async {
        let mgr = self.launchAgentsManager
        let agents = await Task.detached(priority: .userInitiated) {
            mgr.listUserAgents()
        }.value
        self.launchAgents = agents
    }

    public func removeLaunchAgent(_ agent: LaunchAgentItem) async {
        let finding = launchAgentsManager.buildRemovalFinding(for: agent)
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if !isDryRun && results.allSatisfy(\.succeeded) {
            launchAgents.removeAll { $0.id == agent.id }
            statusMessage = "Агент \(agent.label) выгружен и перенесён в Корзину."
        } else if isDryRun {
            statusMessage = "Dry-Run: агент \(agent.label) готов к выгрузке."
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        guard Bundle.main.bundleIdentifier != nil else {
            rulesExportMessage = "Автозапуск доступен только при запуске из бандла CliCla.app."
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            errorBanner = "Не удалось изменить автозапуск: \(error.localizedDescription)"
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    public func exportDefaultRulesAndReveal() {
        let supportDir = "\(NSHomeDirectory())/Library/Application Support/CliCla"
        let rulesPath = "\(supportDir)/rules.json"
        try? FileManager.default.createDirectory(atPath: supportDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(DefaultRules.builtInRules) {
            try? data.write(to: URL(fileURLWithPath: rulesPath), options: .atomic)
            rulesExportMessage = "Правила сохранены в \(rulesPath)"
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rulesPath)])
        }
    }

    public func pickSourceRepoFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Выбрать репозиторий CliCla"
        if panel.runModal() == .OK, let url = panel.url {
            sourceRepoPath = url.path
            Task { await checkLocalRepoUpdate() }
        }
    }

    public func checkLocalRepoUpdate() async {
        guard !sourceRepoPath.isEmpty else { return }
        isCheckingUpdates = true
        let res = await localRepoUpdater.check(repoPath: sourceRepoPath, allowNetworkFetch: true)
        switch res {
        case .success(let check):
            self.localRepoCheck = check
        case .failure(let err):
            self.updateLogOutput = err.localizedDescription
        }
        isCheckingUpdates = false
    }

    public func runLocalRepoUpdate(force: Bool = false) async {
        guard !sourceRepoPath.isEmpty, !isUpdatingApp else { return }
        isUpdatingApp = true
        updateLogOutput = "Запускаю update.sh...\n"

        let outcome = await localRepoUpdater.runUpdate(
            repoPath: sourceRepoPath,
            fromAppPID: ProcessInfo.processInfo.processIdentifier,
            noPull: false,
            force: force
        ) { [weak self] text in
            Task { @MainActor in
                self?.updateLogOutput = text
            }
        }

        switch outcome {
        case .relaunchScheduled(let log):
            updateLogOutput = log + "\nПерезапускаю CliCla..."
            try? await Task.sleep(for: .milliseconds(300))
            NSApplication.shared.terminate(nil)
        case .upToDate(let log), .completed(let log):
            updateLogOutput = log
            await checkLocalRepoUpdate()
        case .failed(let err):
            updateLogOutput = "Ошибка обновления:\n\(err)"
        }
        isUpdatingApp = false
    }

    public func checkGitHubRelease() async {
        isCheckingUpdates = true
        self.githubUpdateStatus = await githubUpdater.checkLatestRelease(repoSlug: githubRepoSlug)
        isCheckingUpdates = false
    }

    public func installGitHubRelease(_ release: GitHubReleaseInfo) async {
        guard !isUpdatingApp else { return }
        isUpdatingApp = true
        updateLogOutput = "Загружаю релиз \(release.tagName)...\n"

        let outcome = await githubUpdater.downloadAndInstall(
            release: release,
            fromAppPID: ProcessInfo.processInfo.processIdentifier
        ) { [weak self] step in
            Task { @MainActor in
                self?.updateLogOutput += "\(step)\n"
            }
        }

        switch outcome {
        case .relaunchScheduled(let msg):
            updateLogOutput += "\(msg)\nПерезапускаю CliCla..."
            try? await Task.sleep(for: .milliseconds(300))
            NSApplication.shared.terminate(nil)
        case .failed(let err):
            updateLogOutput += "Ошибка: \(err)\n"
        }
        isUpdatingApp = false
    }

    public func relaunchInstalledApp() {
        let appURL = URL(fileURLWithPath: "/Applications/CliCla.app")
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, _ in
            Task { @MainActor in
                NSApplication.shared.terminate(nil)
            }
        }
    }

    public func runGrowthDiffNow() async {
        guard !isCheckingGrowth else { return }
        isCheckingGrowth = true
        let deltas = await diskMonitor.computeGrowthDiff(minGrowthBytes: 10 * 1024 * 1024)
        self.recentGrowthDeltas = deltas
        self.isCheckingGrowth = false
    }

    public func scanInstalledApps() async {
        guard !isScanningApps else { return }
        isScanningApps = true
        let uninstallerRef = self.uninstaller
        let apps = await Task.detached(priority: .userInitiated) {
            uninstallerRef.discoverInstalledApps()
        }.value
        self.installedApps = apps
        self.isScanningApps = false
    }

    public func uninstallApp(_ app: InstalledAppRecord) async {
        guard !isCleaning else { return }
        isCleaning = true
        let uninstallFindings = uninstaller.buildUninstallFindings(for: app, includeAppBundle: true)
        let results = await orchestrator.executor.execute(findings: uninstallFindings, dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if !isDryRun && results.allSatisfy(\.succeeded) {
            installedApps.removeAll { $0.id == app.id }
            statusMessage = "Приложение \(app.name) и его хвосты перенесены в Корзину."
        } else if isDryRun {
            statusMessage = "Dry-Run деинсталляции \(app.name): \(results.count) объектов."
        }
        isCleaning = false
    }

    public var selectedFindings: [Finding] {
        findings.filter { $0.isSelected && !$0.isBlockedBySafety }
    }

    public var selectedBytes: Int64 {
        selectedFindings.reduce(0) { $0 + $1.estimatedBytes }
    }

    public var liveSafeReclaimableBytes: Int64 {
        findings.filter { $0.risk == .safe && !$0.isBlockedBySafety }
            .reduce(0) { $0 + $1.estimatedBytes }
    }

    public var liveTotalReclaimableBytes: Int64 {
        findings.filter { $0.risk != .personal && !$0.isBlockedBySafety }
            .reduce(0) { $0 + $1.estimatedBytes }
    }

    public func findings(for risk: RiskLevel) -> [Finding] {
        findings.filter { $0.risk == risk }
    }

    public func runScan() async {
        guard !isScanning else { return }
        isScanning = true
        errorBanner = nil
        lastCleanupResults = []
        let token = ScanCancellationToken()
        activeScanCancellation = token
        statusMessage = L10n.t("Запускаю аудит...", "Starting disk audit...", lang: language)

        let result = await orchestrator.runScan(aiConfig: nil, cancellationToken: token) { [weak self] msg in
            Task { @MainActor in
                self?.statusMessage = msg
            }
        }

        self.activeScanCancellation = nil
        self.report = result
        self.findings = result.findings
        self.currentPayload = orchestrator.previewAIPayload(for: result)
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        self.isScanning = false
        if token.isCancelled {
            self.statusMessage = L10n.t("Сканирование отменено.", "Scan cancelled.", lang: language)
        } else {
            self.statusMessage = L10n.t(
                String(format: "Аудит завершён за %.1f сек (%d файлов)", result.durationSeconds, result.totalScannedFiles),
                String(format: "Audit finished in %.1fs (%d files)", result.durationSeconds, result.totalScannedFiles),
                lang: language
            )
        }
    }

    public func runAIOnGrayZone() async {
        guard let report, !isAnalyzingAI else { return }
        isAnalyzingAI = true
        errorBanner = nil
        statusMessage = "Отправляю санитизированную «серую зону» в AI..."

        let payload = currentPayload ?? orchestrator.previewAIPayload(for: report)
        let nodesByPath = Dictionary(uniqueKeysWithValues: report.grayZoneNodes.map { ($0.path, $0) })
        let openFiles = orchestrator.enricher.snapshotOpenFiles()
        var contexts: [String: EnrichmentContext] = [:]
        for node in report.grayZoneNodes {
            contexts[node.path] = orchestrator.enricher.enrich(node: node, openFiles: openFiles)
        }

        do {
            let aiFindings = try await orchestrator.aiAnalyzer.classify(
                payload: payload,
                nodesByPath: nodesByPath,
                contextsByPath: contexts,
                config: aiConfig
            )
            let guarded = orchestrator.safetyGuard.enforce(on: aiFindings)
            // Merge without duplicating paths
            let existingPaths = Set(findings.map(\.path))
            let fresh = guarded.filter { !existingPaths.contains($0.path) }
            findings.append(contentsOf: fresh)
            findings.sort {
                if $0.risk != $1.risk { return $0.risk < $1.risk }
                return $0.estimatedBytes > $1.estimatedBytes
            }
            statusMessage = "AI классифицировал \(fresh.count) папок (все ограничены Группой B/C)."
        } catch {
            errorBanner = error.localizedDescription
            statusMessage = "Ошибка AI-анализа"
        }

        isAnalyzingAI = false
    }

    public func toggleSelection(id: String) {
        guard let idx = findings.firstIndex(where: { $0.id == id }) else { return }
        guard !findings[idx].isBlockedBySafety else { return }
        findings[idx].isSelected.toggle()
    }

    public func selectAllSafe() {
        for idx in findings.indices {
            if findings[idx].risk == .safe && !findings[idx].isBlockedBySafety {
                findings[idx].isSelected = true
            }
        }
    }

    public func clearSelections() {
        for idx in findings.indices {
            findings[idx].isSelected = false
        }
    }

    public func executeSelectedCleanup() async {
        let targets = selectedFindings
        guard !targets.isEmpty, !isCleaning else { return }
        isCleaning = true
        errorBanner = nil
        statusMessage = isDryRun
            ? L10n.t("Выполняю Dry-Run симуляцию...", "Running Dry-Run simulation...", lang: language)
            : L10n.t("Выполняю безопасную очистку...", "Running safe cleanup...", lang: language)

        let results = await orchestrator.executor.execute(findings: targets, dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)

        let freed = results.filter(\.succeeded).reduce(Int64(0)) { $0 + $1.estimatedBytes }
        if isDryRun {
            statusMessage = L10n.t(
                "Dry-Run завершён: будет освобождено \(ByteFormat.string(freed, approximate: true))",
                "Dry-Run complete: would free \(ByteFormat.string(freed, approximate: true))",
                lang: language
            )
        } else {
            // Remove succeeded items from current list
            let succeededIDs = Set(results.filter(\.succeeded).map(\.findingId))
            findings.removeAll { succeededIDs.contains($0.id) }
            statusMessage = L10n.t(
                "Очищено \(succeededIDs.count) объектов (\(ByteFormat.string(freed, approximate: true)))",
                "Cleaned \(succeededIDs.count) items (\(ByteFormat.string(freed, approximate: true)))",
                lang: language
            )
        }
        isCleaning = false
    }

    public func copyShellScriptToClipboard() {
        let targets = selectedFindings.isEmpty ? findings(for: .safe) : selectedFindings
        let script = orchestrator.executor.exportShellScript(for: targets)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(script, forType: .string)
        copiedScriptToast = true
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            copiedScriptToast = false
        }
    }

    public func triggerQuickSafeClean() {
        selectAllSafe()
        guard !selectedFindings.isEmpty else { return }
        if isDryRun {
            Task { await executeSelectedCleanup() }
        } else {
            showConfirmRealClean = true
        }
    }

    public func scanLargeFiles() async {
        guard !isScanningLargeFiles else { return }
        isScanningLargeFiles = true
        let minBytes = Int64(max(10, largeFileMinMB)) * 1024 * 1024
        let scanner = self.largeFilesScanner
        let found = await Task.detached(priority: .userInitiated) {
            scanner.scan(minBytes: minBytes)
        }.value
        self.largeFiles = found
        self.isScanningLargeFiles = false
    }

    public func trashLargeFile(_ record: LargeFileRecord) async {
        guard !isCleaning else { return }
        isCleaning = true
        let finding = largeFilesScanner.buildRemovalFinding(for: record)
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if !isDryRun && results.first?.succeeded == true {
            largeFiles.removeAll { $0.id == record.id }
        }
        isCleaning = false
    }

    public func scanProjectArtifacts() async {
        guard !isScanningProjects else { return }
        isScanningProjects = true
        let projScanner = self.projectArtifactsScanner
        let diskScanner = orchestrator.scanner
        let enricher = orchestrator.enricher
        let found = await Task.detached(priority: .userInitiated) {
            let openFiles = enricher.snapshotOpenFiles()
            return projScanner.scan(scanner: diskScanner, openFiles: openFiles)
        }.value
        self.projectArtifacts = found
        self.isScanningProjects = false
    }

    public func trashProjectArtifact(_ record: ProjectArtifactRecord) async {
        guard !isCleaning else { return }
        isCleaning = true
        let finding = projectArtifactsScanner.buildRemovalFinding(for: record)
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if !isDryRun && results.first?.succeeded == true {
            projectArtifacts.removeAll { $0.id == record.id }
        }
        isCleaning = false
    }

    public func cancelActiveScan() {
        activeScanCancellation?.cancel()
        statusMessage = L10n.t("Отменяю сканирование...", "Cancelling scan...", lang: language)
    }

    public func requestGracefulQuit(bundleId: String) {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
        for app in running {
            _ = app.terminate()
        }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            await scanInstalledApps()
        }
    }

    public func quickLook(path: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        proc.arguments = ["-p", path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
    }

    public func trashLargeFiles(_ records: [LargeFileRecord]) async {
        guard !records.isEmpty, !isCleaning else { return }
        isCleaning = true
        let findingsList = records.map { largeFilesScanner.buildRemovalFinding(for: $0) }
        let results = await orchestrator.executor.execute(findings: findingsList, dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if !isDryRun {
            let removedPaths = Set(results.filter(\.succeeded).map(\.path))
            largeFiles.removeAll { removedPaths.contains($0.path) }
        }
        isCleaning = false
    }

    public func trashProjectArtifacts(_ records: [ProjectArtifactRecord]) async {
        guard !records.isEmpty, !isCleaning else { return }
        isCleaning = true
        let findingsList = records.map { projectArtifactsScanner.buildRemovalFinding(for: $0) }
        let results = await orchestrator.executor.execute(findings: findingsList, dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if !isDryRun {
            let removedPaths = Set(results.filter(\.succeeded).map(\.path))
            projectArtifacts.removeAll { removedPaths.contains($0.artifactPath) }
        }
        isCleaning = false
    }

    public func inspectSpaceLens(path: String) async {
        guard !isScanningSpaceLens else { return }
        isScanningSpaceLens = true
        spaceLensPath = path
        let lens = self.spaceLensScanner
        let disk = orchestrator.scanner
        let entries = await Task.detached(priority: .userInitiated) {
            lens.inspectDirectory(path: path, scanner: disk)
        }.value
        self.spaceLensEntries = entries
        self.isScanningSpaceLens = false
    }

    public func spaceLensGoUp() {
        let parent = (spaceLensPath as NSString).deletingLastPathComponent
        guard !parent.isEmpty, parent != spaceLensPath else { return }
        Task { await inspectSpaceLens(path: parent) }
    }

    public func trashSpaceLensEntry(_ entry: SpaceLensEntry) async {
        guard !isCleaning else { return }
        isCleaning = true
        let finding = spaceLensScanner.buildRemovalFinding(for: entry)
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if !isDryRun && results.first?.succeeded == true {
            spaceLensEntries.removeAll { $0.id == entry.id }
        }
        isCleaning = false
    }

    public func scanDuplicates() async {
        guard !isScanningDuplicates else { return }
        isScanningDuplicates = true
        let scanner = self.duplicatesScanner
        let groups = await Task.detached(priority: .userInitiated) {
            scanner.scan()
        }.value
        self.duplicateGroups = groups
        self.isScanningDuplicates = false
    }

    public func trashDuplicates(_ items: [DuplicateFileItem]) async {
        guard !items.isEmpty, !isCleaning else { return }
        isCleaning = true
        let findingsList = items.map { duplicatesScanner.buildRemovalFinding(for: $0) }
        let results = await orchestrator.executor.execute(findings: findingsList, dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if !isDryRun {
            let removed = Set(results.filter(\.succeeded).map(\.path))
            duplicateGroups = duplicateGroups.compactMap { grp in
                let remaining = grp.files.filter { !removed.contains($0.path) }
                guard remaining.count > 1 else { return nil }
                return DuplicateGroup(sha256Hex: grp.sha256Hex, fileSizeBytes: grp.fileSizeBytes, files: remaining)
            }
        }
        isCleaning = false
    }

    public func scanLocalAIModels() async {
        guard !isScanningAIModels else { return }
        isScanningAIModels = true
        let scanner = self.aiModelsScanner
        let disk = orchestrator.scanner
        let models = await Task.detached(priority: .userInitiated) {
            scanner.scan(scanner: disk)
        }.value
        self.localAIModels = models
        self.isScanningAIModels = false
    }

    public func removeLocalAIModel(_ model: LocalAIModelRecord) async {
        guard !isCleaning else { return }
        isCleaning = true
        let finding = aiModelsScanner.buildRemovalFinding(for: model)
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if !isDryRun && results.first?.succeeded == true {
            localAIModels.removeAll { $0.id == model.id }
        }
        isCleaning = false
    }

    public func ignoreFinding(path: String) {
        ignoredPaths = orchestrator.ignoreStore.add(path: path)
        findings.removeAll { $0.path == path || $0.path.hasPrefix(path + "/") }
    }

    public func restoreIgnoredPath(_ path: String) {
        ignoredPaths = orchestrator.ignoreStore.remove(path: path)
    }

    public func evictICloudFile(_ record: LargeFileRecord) async {
        guard !isCleaning else { return }
        isCleaning = true
        if isDryRun {
            statusMessage = L10n.t(
                "Dry-Run: локальная копия \(record.name) будет удалена (файл останется в iCloud).",
                "Dry-Run: local download of \(record.name) would be evicted (kept in iCloud).",
                lang: language
            )
            isCleaning = false
            return
        }
        let (ok, msg) = largeFilesScanner.evictICloudDownload(path: record.path)
        statusMessage = msg
        if ok {
            largeFiles.removeAll { $0.id == record.id }
        }
        isCleaning = false
    }

    public func scanVMImages() async {
        guard !isScanningVMs else { return }
        isScanningVMs = true
        let scanner = self.vmImagesScanner
        let disk = orchestrator.scanner
        let enricher = orchestrator.enricher
        let found = await Task.detached(priority: .userInitiated) {
            let openFiles = enricher.snapshotOpenFiles()
            return scanner.scan(scanner: disk, openFiles: openFiles)
        }.value
        self.vmImages = found
        self.isScanningVMs = false
    }

    public func trashVMImage(_ record: VMImageRecord) async {
        guard !isCleaning, !record.isRunning else { return }
        isCleaning = true
        let finding = vmImagesScanner.buildRemovalFinding(for: record)
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if !isDryRun && results.first?.succeeded == true {
            vmImages.removeAll { $0.id == record.id }
        }
        isCleaning = false
    }

    public func thinTimeMachineSnapshots() async {
        guard !isCleaning else { return }
        isCleaning = true
        let finding = Finding(
            path: "/",
            displayName: "Time Machine Local Snapshots",
            category: "APFS Snapshots",
            estimatedBytes: report?.metrics.purgeableBytes ?? 0,
            risk: .safe,
            source: .systemCollector,
            explanation: "Прореживание локальных снимков Time Machine через штатный tmutil.",
            consequence: "Освободит локальные снимки APFS без затрагивания внешних бэкапов.",
            action: .nativeCommand(
                executable: "/usr/bin/tmutil",
                arguments: ["thinlocalsnapshots", "/", "10000000000", "4"],
                displayCommand: "tmutil thinlocalsnapshots / 10000000000 4"
            ),
            isSelected: true
        )
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        statusMessage = results.first?.message ?? statusMessage
        isCleaning = false
    }

    public func refreshTrashSize() async {
        let disk = orchestrator.scanner
        let trashPath = "\(NSHomeDirectory())/.Trash"
        let bytes = await Task.detached(priority: .utility) {
            disk.measurePath(trashPath)?.allocatedBytes ?? 0
        }.value
        self.trashSizeBytes = bytes
    }

    public func revealTrash() {
        let url = URL(fileURLWithPath: "\(NSHomeDirectory())/.Trash")
        NSWorkspace.shared.open(url)
    }

    public func checkScheduledReminderIfDue() {
        let days = reminderCadence.intervalDays
        guard days > 0 else { return }
        let lastTs = UserDefaults.standard.double(forKey: Self.lastReminderDateKey)
        let now = Date().timeIntervalSince1970
        if lastTs == 0 {
            UserDefaults.standard.set(now, forKey: Self.lastReminderDateKey)
            return
        }
        if (now - lastTs) >= Double(days * 86_400) {
            UserDefaults.standard.set(now, forKey: Self.lastReminderDateKey)
            NativeNotifier.sendDiskAlert(
                title: L10n.t("CliCla — Пора проверить диск", "CliCla — Time for a Disk Check", lang: language),
                body: L10n.t(
                    "Прошло \(days) дн. с прошлой проверки. Откройте CliCla для безопасной очистки Группы A.",
                    "It has been \(days) days since your last check. Open CliCla for a safe Group A clean.",
                    lang: language
                )
            )
        }
    }

    public func loadHistory() async {
        auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
    }

    public func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    private func saveAIConfig() {
        if let data = try? JSONEncoder().encode(aiConfig) {
            UserDefaults.standard.set(data, forKey: Self.aiConfigKey)
        }
    }

    private func saveMonitorSettings() {
        if let data = try? JSONEncoder().encode(monitorSettings) {
            UserDefaults.standard.set(data, forKey: Self.monitorSettingsKey)
        }
    }
}
