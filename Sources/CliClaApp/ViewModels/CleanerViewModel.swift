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

enum SettingsPage { case general, ai, safety, automation }

public enum WorkspaceGroup: String, CaseIterable, Identifiable {
    case home
    case audit
    case storage
    case system

    public var id: String { rawValue }

    var start: AppSection { sections.first ?? .overview }

    public var sections: [AppSection] {
        switch self {
        case .home: return [.overview]
        case .audit:
            return [.safe, .review, .personal, .grayZone]
        case .storage:
            return [.spaceLens, .largeFiles, .duplicates, .projectArtifacts, .aiModels, .vmImages]
        case .system:
            return [.uninstaller, .launchAgents, .monitor]
        }
    }
}

public enum AppSection: String, CaseIterable, Identifiable {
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
        case .overview: return "internaldrive"
        case .safe: return "checkmark.shield"
        case .review: return "exclamationmark.triangle"
        case .personal: return "lock.shield"
        case .grayZone: return "questionmark.folder"
        case .spaceLens: return "square.grid.2x2"
        case .largeFiles: return "doc.badge.clock"
        case .duplicates: return "doc.on.doc"
        case .projectArtifacts: return "hammer"
        case .aiModels: return "cpu"
        case .vmImages: return "desktopcomputer"
        case .uninstaller: return "app.badge.checkmark"
        case .launchAgents: return "bolt.horizontal"
        case .monitor: return "waveform.path.ecg"
        case .auditLog: return "clock.arrow.circlepath"
        case .settings: return "slider.horizontal.3"
        }
    }

    public var usesFindingsBar: Bool {
        switch self {
        case .overview, .safe, .review, .personal, .grayZone:
            return true
        default:
            return false
        }
    }


}

@MainActor
@Observable
public final class CleanerViewModel {
    var settingsPage: SettingsPage = .general
    public var selectedSection: AppSection = .overview
    public var isScanning: Bool = false
    public var isAnalyzingAI: Bool = false
    public var isCleaning: Bool = false
    public var statusMessage: String = ""
    public var errorBanner: String?

    public private(set) var cacheReport = false
    public var report: ScanReport?
    public var findings: [Finding] = []
    public var lastCleanupResults: [CleanupItemResult] = [] {
        didSet {
            let failures = lastCleanupResults.filter { !$0.succeeded }
            errorBanner = failures.first.map { "\(failures.count) × \(L10n.core($0.message, lang: language))" }
        }
    }
    public var auditHistory: [AuditEntry] = []

    public var showPayloadInspector: Bool = false
    public var currentPayload: SanitizedPayload?
    var pendingCleanup: CleanupRequest?
    public var copiedScriptToast: Bool = false

    var aiFeedback = ""
    var checkingAI = false
    public var aiConfig: AIConfig {
        didSet {
            aiFeedback = ""
            saveAIConfig()
        }
    }
    public var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: Self.languageKey)
            ByteFormat.useEnglishUnits(language == .en)
            if oldValue != language, !isScanning, !isCleaning, let report { statusMessage = auditSummary(report) }
        }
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
    /// Items gathered on the map from any number of folders. Never contains both a folder and its contents.
    private(set) var lensBasket: [SpaceLensEntry] = []
    private var lensCache: [String: [SpaceLensEntry]] = [:]
    private var lensToken: ScanCancellationToken?
    let similar = SimilarModel()
    public var duplicateGroups: [DuplicateGroup] = []
    public var isScanningDuplicates: Bool = false
    public var extendedDuplicates = false
    public var completedDuplicateScan = false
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
    public private(set) var launchAgentsLoaded = false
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

    public private(set) var scanDiagnostics: [String] = []
    var fileQuestion: FileQuestion?
    var requestedAppPath: String?
    var scheduleTask: Task<Void, Never>?
    var scheduleBusy = false
    var readinessByPath = [String: ScheduledCachePolicy.Readiness]()
    var schedulePreview: [Finding] = []
    var schedulePreviewStatus = ""
    var scheduleStatus = UserDefaults.standard.string(forKey: "scheduleStatus.v2") ?? ""
    var leftoverPaths: [String] = []
    let orchestrator = CliClaOrchestrator(rulesEngine: RulesEngine(rules: DefaultRules.loadRules(cacheScan: true), includeCompiler: true))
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
    private var manualTokens: [ManualScan: ScanCancellationToken] = [:]
    private(set) var stopping = Set<ManualScan>()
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
        let savedLang = UserDefaults.standard.string(forKey: Self.languageKey).flatMap(AppLanguage.init) ?? .system
        self.language = savedLang
        ByteFormat.useEnglishUnits(savedLang == .en)
        if Bundle.main.bundleIdentifier != nil {
            self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
        if let data = UserDefaults.standard.data(forKey: Self.aiConfigKey),
           let decoded = try? JSONDecoder().decode(AIConfig.self, from: data) {
            var config = decoded
            if config.provider != .localEndpoint { config.endpointURL = config.provider.defaultBaseURL }
            if config.provider == .anthropic && config.model == "claude-3-5-haiku-latest" {
                config.model = AIProviderKind.anthropic.defaultModel
            }
            // Older versions persisted a key without reliable provider ownership.
            if let legacy = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let key = legacy["apiKey"] as? String, !key.isEmpty {
                config.isEnabled = false
                config.apiKey = key
                self.aiFeedback = L10n.t("Проверьте провайдера и сохраните старый ключ в Связке ключей.", "Check the provider and save the old key to Keychain.", lang: savedLang)
                if Bundle.main.bundleURL.pathExtension == "app" {
                    do {
                        try AIKeychain.importLegacy(config)
                        self.aiFeedback = L10n.t("Ключ перенесён в Связку ключей. Проверьте провайдера перед включением ИИ.", "The key was moved to Keychain. Check the provider before turning on AI.", lang: savedLang)
                    } catch {
                        self.errorBanner = L10n.t("Старый ключ доступен только в этом сеансе. Сохраните его в настройках ИИ.", "The old key is available only in this session. Save it in AI settings.", lang: savedLang)
                    }
                }
            }
            self.aiConfig = config
            if Bundle.main.bundleURL.pathExtension == "app" {
                UserDefaults.standard.set(try? JSONEncoder().encode(config), forKey: Self.aiConfigKey)
            }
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
        let lang = language
        await diskMonitor.start(settings: settings) { [weak self] alert in
            NativeNotifier.sendDiskAlert(title: L10n.t("CliCla — Место на диске", "CliCla — Disk space", lang: lang),
                                         body: L10n.core(alert.summary, lang: lang))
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
        launchAgentsLoaded = true
    }

    public func removeLaunchAgent(_ agent: LaunchAgentItem) async {
        guard !isCleaning else { return }
        isCleaning = true
        defer { isCleaning = false }
        let finding = launchAgentsManager.buildRemovalFinding(for: agent)
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: false)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if results.allSatisfy(\.succeeded) {
            launchAgents.removeAll { $0.id == agent.id }
            statusMessage = L10n.t("Агент \(agent.label) выгружен и перенесён в Корзину.", "Agent \(agent.label) was unloaded and moved to the Trash.", lang: language)

        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        guard Bundle.main.bundleIdentifier != nil else {
            rulesExportMessage = L10n.t("Автозапуск доступен только при запуске из CliCla.app.", "Launch at login works only when running CliCla.app.", lang: language)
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
            errorBanner = L10n.t("Не удалось изменить автозапуск: \(error.localizedDescription)", "Could not change launch at login: \(error.localizedDescription)", lang: language)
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
            if !FileManager.default.fileExists(atPath: rulesPath) {
                do { try data.write(to: URL(fileURLWithPath: rulesPath), options: .withoutOverwriting) }
                catch { errorBanner = error.localizedDescription; return }
            }
            rulesExportMessage = L10n.t("Файл правил: ", "Rules file: ", lang: language) + rulesPath
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rulesPath)])
        }
    }

    public func pickSourceRepoFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.t("Выбрать репозиторий CliCla", "Choose CliCla repository", lang: language)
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
        updateLogOutput = L10n.t("Запускаю update.sh...\n", "Running update.sh...\n", lang: language)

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
            updateLogOutput = log + "\n" + L10n.t("Перезапускаю CliCla...", "Relaunching CliCla...", lang: language)
            try? await Task.sleep(for: .milliseconds(300))
            NSApplication.shared.terminate(nil)
        case .upToDate(let log), .completed(let log):
            updateLogOutput = log
            await checkLocalRepoUpdate()
        case .failed(let err):
            updateLogOutput = L10n.t("Ошибка обновления:", "Update failed:", lang: language) + "\n" + L10n.core(err, lang: language)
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
        updateLogOutput = ""

        let outcome = await githubUpdater.downloadAndInstall(
            release: release,
            fromAppPID: ProcessInfo.processInfo.processIdentifier
        ) { [weak self] step in
            Task { @MainActor in
                guard let self else { return }
                self.updateLogOutput += L10n.core(step, lang: self.language) + "\n"
            }
        }

        switch outcome {
        case .relaunchScheduled(let msg):
            updateLogOutput += L10n.core(msg, lang: language) + "\n" + L10n.t("Перезапускаю CliCla...", "Relaunching CliCla...", lang: language)
            try? await Task.sleep(for: .milliseconds(300))
            NSApplication.shared.terminate(nil)
        case .failed(let err):
            updateLogOutput += L10n.t("Ошибка: ", "Error: ", lang: language) + L10n.core(err, lang: language) + "\n"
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

    /// Searches the user starts by hand. Each can be stopped, and then the previous results stay on screen.
    enum ManualScan: Hashable { case apps, large, projects, duplicates, models, machines }

    func cancel(_ scan: ManualScan) {
        manualTokens[scan]?.cancel()
        stopping.insert(scan)
    }

    private func manual<T: Sendable>(_ scan: ManualScan, _ work: @escaping @Sendable (ScanCancellationToken) -> T) async -> T? {
        let token = ScanCancellationToken()
        manualTokens[scan] = token
        let value = await Task.detached(priority: .userInitiated) { work(token) }.value
        manualTokens[scan] = nil
        stopping.remove(scan)
        return token.isCancelled ? nil : value
    }

    public func scanInstalledApps() async {
        guard !isScanningApps else { return }
        isScanningApps = true
        let uninstallerRef = self.uninstaller
        if let apps = await manual(.apps, { uninstallerRef.discoverInstalledApps(token: $0) }) { installedApps = apps }
        self.isScanningApps = false
    }

    public func uninstallApp(_ app: InstalledAppRecord, including paths: Set<String> = []) async {
        guard !app.protected, !isCleaning else { return }
        isCleaning = true
        guard !app.isRunning, NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleId).isEmpty else {
            isCleaning = false
            errorBanner = L10n.t("Закройте программу и повторите поиск.", "Quit the app and scan again.", lang: language)
            return
        }
        let uninstallFindings = uninstaller.buildUninstallFindings(for: app, includeAppBundle: true)
            .filter { $0.path == app.appPath || paths.contains($0.path) }
        guard uninstallFindings.first?.path == app.appPath, uninstallFindings.count == paths.count + 1 else {
            isCleaning = false
            return
        }
        var results = [CleanupItemResult]()
        for target in uninstallFindings {
            guard NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleId).isEmpty else { break }
            let step = await orchestrator.executor.execute(findings: [target], dryRun: false)
            results += step
            if step.first?.succeeded != true { break }
        }
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if results.count == uninstallFindings.count && results.allSatisfy(\.succeeded) {
            installedApps.removeAll { $0.id == app.id }
            statusMessage = L10n.t("Приложение \(app.name) и выбранные объекты перенесены в Корзину.", "\(app.name) and the selected items were moved to the Trash.", lang: language)
        } else {
            if results.first?.succeeded == true { installedApps.removeAll { $0.id == app.id } }
            if errorBanner == nil {
                errorBanner = L10n.t("Операция прервана. Проверьте журнал и обновите список.", "Operation interrupted. Check the log and refresh.", lang: language)
            }

        }
        isCleaning = false
    }

    public var selectedFindings: [Finding] {
        findings.filter { $0.risk != .personal && $0.isSelected && !$0.isBlockedBySafety }
    }

    public var selectedBytes: Int64 {
        selectedFindings.estimatedFootprint
    }

    public var liveSafeReclaimableBytes: Int64 {
        findings.filter { $0.risk == .safe && !$0.isBlockedBySafety }
            .estimatedFootprint
    }

    public var liveTotalReclaimableBytes: Int64 {
        findings.filter { $0.risk != .personal && !$0.isBlockedBySafety }
            .estimatedFootprint
    }

    public func findings(for risk: RiskLevel) -> [Finding] {
        findings.filter { $0.risk == risk }
    }

    func exclusionsReady() -> Bool {
        guard orchestrator.ignoreStore.validatedPaths() != nil else {
            errorBanner = L10n.t("Не удалось прочитать исключения. Очистка заблокирована. Проверьте файл ~/Library/Application Support/CliCla/ignore.json.",
                                "Cannot read exclusions. Cleanup blocked. Check ~/Library/Application Support/CliCla/ignore.json.", lang: language)
            return false
        }
        return true
    }

    public func runScan(cachesOnly: Bool = false) async {
        guard !isScanning, !isCleaning, !isAnalyzingAI else { return }
        guard exclusionsReady() else { return }
        isScanning = true
        errorBanner = nil
        lastCleanupResults = []
        let token = ScanCancellationToken()
        activeScanCancellation = token
        statusMessage = L10n.t("Начинаю проверку...", "Starting the scan...", lang: language)

        let result: ScanReport
        if cachesOnly {
            statusMessage = L10n.t("Проверяю кэши программ…", "Checking app caches…", lang: language)
            result = await orchestrator.runCacheScan(token: token)
        } else {
            result = await orchestrator.runScan(aiConfig: nil, cancellationToken: token) { [weak self] msg in
                Task { @MainActor in
                    guard self?.isScanning == true else { return }
                    if let self { self.statusMessage = L10n.core(msg, lang: self.language) }
                }
            }
        }

        self.activeScanCancellation = nil
        guard !token.isCancelled else {
            isScanning = false
            statusMessage = L10n.t("Сканирование отменено.", "Scan cancelled.", lang: language)
            return
        }
        self.scanDiagnostics = token.diagnostics
        self.cacheReport = cachesOnly
        self.report = result
        self.findings = result.findings
        // A full scan with an older exported rule set must not silently select new paths.
        if !cachesOnly {
            let approved = Set(DefaultRules.loadRules().filter { $0.risk == .safe }.map { NSHomeDirectory() + "/" + $0.relativePath })
            for index in findings.indices where findings[index].source == .deterministicRule &&
                    !approved.contains(findings[index].path) {
                findings[index].isSelected = false
            }
        }
        self.currentPayload = orchestrator.previewAIPayload(for: result)
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        self.isScanning = false
        self.statusMessage = auditSummary(result)
    }

    private func auditSummary(_ result: ScanReport) -> String {
        let seconds = result.durationSeconds.formatted(.number.precision(.fractionLength(1)).locale(language.locale))
        let files = result.totalScannedFiles.formatted(.number.locale(language.locale))
        return L10n.t("Проверка заняла \(seconds) с. Файлов: \(files)", "Scan took \(seconds) s. Files: \(files)", lang: language)
    }

    private var activeAIConfig: AIConfig {
        var config = aiConfig
        config.respondInEnglish = language == .en
        return config
    }

    public func runAIOnGrayZone() async {
        guard let report, let payload = currentPayload, !payload.items.isEmpty,
              !isAnalyzingAI, !isScanning, !isCleaning, !checkingAI else { return }
        let config = activeAIConfig
        defer { isAnalyzingAI = false }
        isAnalyzingAI = true
        errorBanner = nil
        statusMessage = L10n.t("ИИ анализирует папки…", "AI is reviewing the folders…", lang: language)

        let nodesByPath = Dictionary(uniqueKeysWithValues: report.grayZoneNodes.map { ($0.path, $0) })
        let contexts = report.grayContexts ?? [:]
        do {
            let aiFindings = try await orchestrator.aiAnalyzer.classify(
                payload: payload,
                nodesByPath: nodesByPath,
                contextsByPath: contexts,
                config: try AIKeychain.forRequest(config)
            )
            guard config == activeAIConfig, currentPayload == payload else {
                statusMessage = L10n.t("Настройки или список изменились. Повторите анализ ИИ.", "Settings or the list changed. Run AI analysis again.", lang: language)
                return
            }
            findings.removeAll { $0.source == .aiEstimate }
            let guarded = orchestrator.safetyGuard.enforce(on: aiFindings)
            // Merge without duplicating paths
            let existingPaths = Set(findings.map(\.path))
            let fresh = guarded.filter { !existingPaths.contains($0.path) }
            findings.append(contentsOf: fresh)
            findings.sort {
                if $0.risk != $1.risk { return $0.risk < $1.risk }
                return $0.estimatedBytes > $1.estimatedBytes
            }
            statusMessage = L10n.t("ИИ проверил папок: \(fresh.count). Отметьте нужные сами.", "AI reviewed \(fresh.count) folders. Pick the ones you want yourself.", lang: language)
        } catch {
            errorBanner = L10n.core(error.localizedDescription, lang: language)
            statusMessage = L10n.t("ИИ недоступен. Результаты локальной проверки сохранены.", "AI unavailable. Local results are unchanged.", lang: language)
        }
    }

    func testAIConnection() async {
        guard !checkingAI, !isAnalyzingAI else { return }
        checkingAI = true
        defer { checkingAI = false }
        let config = activeAIConfig
        aiFeedback = ""
        do {
            try await orchestrator.aiAnalyzer.checkConnection(config: try AIKeychain.forRequest(config))
            if config == activeAIConfig {
                aiFeedback = L10n.t("Модель вернула корректный ответ.", "Valid model response.", lang: language)
            }
        } catch {
            if config == activeAIConfig { aiFeedback = L10n.core(error.localizedDescription, lang: language) }
        }
    }

    public func toggleSelection(id: String) {
        guard let idx = findings.firstIndex(where: { $0.id == id }) else { return }
        guard findings[idx].risk != .personal, !findings[idx].isBlockedBySafety else { return }
        findings[idx].isSelected.toggle()
    }

    public func selectAllSafe(visible: Set<String>? = nil) {
        for idx in findings.indices where visible?.contains(findings[idx].id) != false {
            if findings[idx].risk == .safe && !findings[idx].isBlockedBySafety {
                findings[idx].isSelected = true
            }
        }
    }

    /// "Select all" for the review list: only what the Trash can give back, and never an AI estimate.
    func canBulkSelect(_ item: Finding) -> Bool {
        guard !item.isBlockedBySafety, item.source != .aiEstimate else { return false }
        return item.risk == .safe || (item.risk == .review && item.action == .moveToTrash)
    }

    func selectAll(_ ids: Set<String>) {
        for idx in findings.indices where ids.contains(findings[idx].id) && canBulkSelect(findings[idx]) {
            findings[idx].isSelected = true
        }
    }

    public func clearSelections() {
        for idx in findings.indices {
            findings[idx].isSelected = false
        }
    }

    func requestCleanupConfirmation() {
        guard !isCleaning, !isScanning, !isAnalyzingAI, !selectedFindings.isEmpty else { return }
        pendingCleanup = CleanupRequest(items: selectedFindings)
    }

    func executeSelectedCleanup(confirmed: CleanupRequest?) async {
        let targets = selectedFindings
        guard !targets.isEmpty, !isCleaning, !isScanning, !isAnalyzingAI else { return }
        guard confirmed?.items == targets else {
            errorBanner = L10n.t("Выбор изменился. Проверьте список ещё раз.",
                                 "Selection changed. Review the list again.", lang: language)
            return
        }
        isCleaning = true
        errorBanner = nil
        statusMessage = L10n.t("Выполняю безопасную очистку...", "Running safe cleanup...", lang: language)

        let results = await orchestrator.executor.execute(findings: targets, dryRun: false)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)

        let succeededIDs = Set(results.filter(\.succeeded).map(\.findingId))
        findings.removeAll { succeededIDs.contains($0.id) }
        await refreshTrashSize()
        statusMessage = actionSummary(results.filter(\.succeeded).map(\.action))
        isCleaning = false
    }

    func actionSummary(_ actions: [ActionKind]) -> String {
        var trash = 0, direct = 0, commands = 0
        for action in actions {
            switch action {
            case .moveToTrash, .launchdBootoutAndTrash: trash += 1
            case .directUnlink: direct += 1
            case .nativeCommand: commands += 1
            }
        }
        return L10n.t("В Корзину: \(trash). Безвозвратно: \(direct). Штатные команды: \(commands).",
                      "Trash: \(trash). Permanent deletion: \(direct). Native commands: \(commands).", lang: language)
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
        guard !isScanning, !isCleaning, !isAnalyzingAI, pendingCleanup == nil else { return }
        // Quick cleanup promises only group A, even after a manual selection in B.
        clearSelections()
        selectAllSafe()
        guard !selectedFindings.isEmpty else { return }
        requestCleanupConfirmation()
    }

    var extraRoots = UserDefaults.standard.stringArray(forKey: "extraLargeRoots") ?? [] {
        didSet { UserDefaults.standard.set(extraRoots, forKey: "extraLargeRoots") }
    }

    public func scanLargeFiles() async {
        guard !isScanningLargeFiles else { return }
        isScanningLargeFiles = true
        let minBytes = Int64(max(10, largeFileMinMB)) * 1024 * 1024
        let extra = extraRoots.filter { FinderTarget.parse([URL(fileURLWithPath: $0)]) == .folder($0) }
        let roots = LargeFilesScanner.defaultRoots + extra
        let ignore = orchestrator.ignoreStore
        let scanner = self.largeFilesScanner
        let found = await manual(.large) { token in
            let excluded = ignore.loadPaths()
            return scanner.scan(roots: roots, minBytes: minBytes, token: token).filter { !ignore.isIgnored($0.path, ignoredPaths: excluded) }
        }
        if let found { largeFiles = found }
        self.isScanningLargeFiles = false
    }

    public func trashLargeFile(_ record: LargeFileRecord) async {
        guard !isCleaning else { return }
        isCleaning = true
        let finding = largeFilesScanner.buildRemovalFinding(for: record)
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: false)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if results.first?.succeeded == true {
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
        let found = await manual(.projects) { token in
            projScanner.scan(scanner: diskScanner, openFiles: enricher.snapshotOpenFiles(), token: token)
        }
        if let found { projectArtifacts = found }
        self.isScanningProjects = false
    }

    public func trashProjectArtifact(_ record: ProjectArtifactRecord) async {
        guard !isCleaning else { return }
        isCleaning = true
        let finding = projectArtifactsScanner.buildRemovalFinding(for: record)
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: false)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if results.first?.succeeded == true {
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
        let results = await orchestrator.executor.execute(findings: findingsList, dryRun: false)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        let removedPaths = Set(results.filter(\.succeeded).map(\.path))
        largeFiles.removeAll { removedPaths.contains($0.path) }
        isCleaning = false
    }

    public func trashProjectArtifacts(_ records: [ProjectArtifactRecord]) async {
        guard !records.isEmpty, !isCleaning else { return }
        isCleaning = true
        let findingsList = records.map { projectArtifactsScanner.buildRemovalFinding(for: $0) }
        let results = await orchestrator.executor.execute(findings: findingsList, dryRun: false)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        let removedPaths = Set(results.filter(\.succeeded).map(\.path))
        projectArtifacts.removeAll { removedPaths.contains($0.artifactPath) }
        isCleaning = false
    }

    /// Visited folders open at once. A nested folder shows its known contents while the full scan runs.
    public func inspectSpaceLens(path: String, refresh: Bool = false) async {
        lensToken?.cancel()
        if !refresh, let known = lensCache[path] {
            lensToken = nil
            spaceLensPath = path
            spaceLensEntries = known
            isScanningSpaceLens = false
            return
        }
        let token = ScanCancellationToken()
        lensToken = token
        if path != spaceLensPath { spaceLensEntries = lensPreview(path) }
        spaceLensPath = path
        isScanningSpaceLens = true
        let lens = self.spaceLensScanner
        let disk = orchestrator.scanner
        let entries = await Task.detached(priority: .userInitiated) {
            lens.inspectDirectory(path: path, scanner: disk, cancellationToken: token)
        }.value
        guard lensToken === token, !token.isCancelled else { return }
        lensToken = nil
        lensCache[path] = entries
        spaceLensEntries = entries
        isScanningSpaceLens = false
    }

    /// Every finished scan already knows two more levels, so moving up or down starts with real contents.
    private func lensPreview(_ path: String) -> [SpaceLensEntry] {
        for entries in lensCache.values {
            for first in entries where path == first.path || path.hasPrefix(first.path + "/") {
                if first.path == path { return first.children }
                if let second = first.children.first(where: { $0.path == path }) { return second.children }
            }
        }
        return []
    }

    public func spaceLensGoUp() {
        let parent = (spaceLensPath as NSString).deletingLastPathComponent
        guard !parent.isEmpty, parent != spaceLensPath else { return }
        Task { await inspectSpaceLens(path: parent) }
    }

    func toggleBasket(_ entry: SpaceLensEntry) {
        if lensBasket.contains(where: { $0.path == entry.path }) {
            lensBasket.removeAll { $0.path == entry.path }
            return
        }
        guard SafetyGuard().isPathSafeToMutate(entry.path).safe else {
            errorBanner = L10n.t("Папка «\(entry.name)» защищена. Откройте её и выберите объекты внутри.",
                                 "“\(entry.name)” is protected. Open it and pick items inside.", lang: language)
            return
        }
        lensBasket.removeAll { $0.path.hasPrefix(entry.path + "/") || entry.path.hasPrefix($0.path + "/") }
        lensBasket.append(entry)
    }

    func clearBasket() { lensBasket = [] }

    func trashLensItems(_ entries: [SpaceLensEntry]) async {
        guard !isCleaning, !entries.isEmpty else { return }
        isCleaning = true
        let targets = entries.map { spaceLensScanner.buildRemovalFinding(for: $0) }
        let results = await orchestrator.executor.execute(findings: targets, dryRun: false)
        await finishManualTrash(results)
        let removed = Set(results.filter(\.succeeded).map(\.path))
        lensBasket.removeAll { removed.contains($0.path) }
        isCleaning = false
        guard !removed.isEmpty else { return }
        lensCache = [:]
        spaceLensEntries.removeAll { removed.contains($0.path) }
        await inspectSpaceLens(path: spaceLensPath, refresh: true)
    }

    func trashSimilar() async {
        let items = similar.selectedItems
        guard !isCleaning, !items.isEmpty, exclusionsReady() else { return }
        isCleaning = true
        defer { isCleaning = false }
        let groups = similar.groups
        let paths = Set(items.map(\.id))
        guard await Task.detached(operation: { SimilarScan.canRemove(paths, from: groups) }).value else {
            errorBanner = L10n.t("Файлы изменились после сравнения. Запустите поиск ещё раз.",
                                 "Files changed since the comparison. Run it again.", lang: language)
            return
        }
        let results = await orchestrator.executor.execute(findings: items.map {
            Finding.manualTrash(path: $0.id, name: $0.url.lastPathComponent, category: "Похожие файлы", bytes: $0.bytes,
                                explanation: "Выбрано вручную среди похожих файлов.", identity: $0.identity)
        }, dryRun: false)
        await finishManualTrash(results)
        similar.forget(Set(results.filter(\.succeeded).map(\.path)))
    }

    /// Manual screens have no result list of their own, so a refusal must be visible.
    private func finishManualTrash(_ results: [CleanupItemResult]) async {
        lastCleanupResults = results
        auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        await refreshTrashSize()
        let failed = results.filter { !$0.succeeded }
        errorBanner = failed.isEmpty ? nil : L10n.t("Не перенесено: \(failed.count). ", "Not moved: \(failed.count). ", lang: language)
            + L10n.core(failed.first?.message ?? "", lang: language)
    }

    public func scanDuplicates() async {
        guard !isScanningDuplicates, !isCleaning else { return }
        isScanningDuplicates = true
        let extended = extendedDuplicates
        let scanner = self.duplicatesScanner
        let groups = await manual(.duplicates) { extended ? scanner.scanExtended(token: $0) : scanner.scan(token: $0) }
        if let groups {
            completedDuplicateScan = true
            duplicateGroups = groups
        }
        self.isScanningDuplicates = false
    }

    public func trashDuplicates(_ items: [DuplicateFileItem]) async {
        guard !isScanningDuplicates, !items.isEmpty, !isCleaning else { return }
        isCleaning = true
        let scanner = duplicatesScanner
        let groups = duplicateGroups
        let valid = await Task.detached(priority: .userInitiated) {
            scanner.canRemove(items, from: groups)
        }.value
        guard valid else {
            isCleaning = false
            errorBanner = L10n.t("Оставьте одну неизменённую копию в каждой группе и повторите поиск.",
                                 "Keep one unchanged copy per group and scan again.", lang: language)
            return
        }
        let findingsList = duplicatesScanner.buildRemovalFindings(for: items, in: groups)
        let results = await orchestrator.executor.execute(findings: findingsList, dryRun: false)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        let removed = Set(results.filter(\.succeeded).map(\.path))
        duplicateGroups = duplicateGroups.compactMap { grp in
            let remaining = grp.files.filter { !removed.contains($0.path) }
            guard remaining.count > 1 else { return nil }
            return DuplicateGroup(sha256Hex: grp.sha256Hex, fileSizeBytes: grp.fileSizeBytes, files: remaining)
        }
        isCleaning = false
    }

    public func scanLocalAIModels() async {
        guard !isScanningAIModels else { return }
        isScanningAIModels = true
        let scanner = self.aiModelsScanner
        let disk = orchestrator.scanner
        if let models = await manual(.models, { scanner.scan(scanner: disk, token: $0) }) { localAIModels = models }
        self.isScanningAIModels = false
    }

    public func removeLocalAIModel(_ model: LocalAIModelRecord) async {
        guard !isCleaning else { return }
        isCleaning = true
        let finding = aiModelsScanner.buildRemovalFinding(for: model)
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: false)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if results.first?.succeeded == true {
            localAIModels.removeAll { $0.id == model.id }
        }
        isCleaning = false
    }

    public func ignoreFinding(path: String) {
        guard exclusionsReady() else { return }
        ignoredPaths = orchestrator.ignoreStore.add(path: path)
        currentPayload = report.map { orchestrator.previewAIPayload(for: $0) }
        let ignore = orchestrator.ignoreStore
        let paths = ignoredPaths
        findings.removeAll { ignore.isIgnored($0.path, ignoredPaths: paths) }
    }

    public func restoreIgnoredPath(_ path: String) {
        guard exclusionsReady() else { return }
        ignoredPaths = orchestrator.ignoreStore.remove(path: path)
        currentPayload = report.map { orchestrator.previewAIPayload(for: $0) }
    }

    public func evictICloudFile(_ record: LargeFileRecord) async {
        guard !isCleaning else { return }
        isCleaning = true
        guard !orchestrator.ignoreStore.isIgnored(record.path) else {
            errorBanner = L10n.t("Путь находится в исключениях.", "The path is in the ignore list.", lang: language)
            isCleaning = false
            return
        }
        guard let identity = record.scannedIdentity, FileIdentity(path: record.path) == identity,
              SafetyGuard().isPathSafeToMutate(record.path).safe else {
            errorBanner = L10n.t("Объект изменился. Повторите поиск.", "Item changed. Scan again.", lang: language)
            isCleaning = false
            return
        }
        let (ok, msg) = largeFilesScanner.evictICloudDownload(path: record.path)
        statusMessage = L10n.core(msg, lang: language)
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
        let found = await manual(.machines) { scanner.scan(scanner: disk, openFiles: enricher.snapshotOpenFiles(), token: $0) }
        if let found { vmImages = found }
        self.isScanningVMs = false
    }

    public func trashVMImage(_ record: VMImageRecord) async {
        guard !isCleaning, !record.isRunning else { return }
        isCleaning = true
        let finding = vmImagesScanner.buildRemovalFinding(for: record)
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: false)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if results.first?.succeeded == true {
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
        let results = await orchestrator.executor.execute(findings: [finding], dryRun: false)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        statusMessage = results.first.map { L10n.core($0.message, lang: language) } ?? statusMessage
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
                    "Прошло \(days) дн. с прошлой проверки. Откройте CliCla и очистите безопасные кэши.",
                    "It has been \(days) days since your last check. Open CliCla to clear safe caches.",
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
