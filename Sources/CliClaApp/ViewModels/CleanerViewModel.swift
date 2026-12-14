import Foundation
import SwiftUI
import AppKit
import CliClaCore

public enum SidebarSection: String, CaseIterable, Identifiable {
    case overview = "Обзор"
    case safe = "Группа A — Безопасно"
    case review = "Группа B — Проверить"
    case personal = "Группа C — Личное"
    case grayZone = "Серая зона"
    case auditLog = "Журнал"
    case settings = "Настройки AI"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.bottom.50percent"
        case .safe: return "checkmark.shield.fill"
        case .review: return "exclamationmark.triangle.fill"
        case .personal: return "lock.shield.fill"
        case .grayZone: return "sparkles"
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

    private let orchestrator = CliClaOrchestrator()
    private static let aiConfigKey = "clicla.aiConfig.v1"

    public init() {
        if let data = UserDefaults.standard.data(forKey: Self.aiConfigKey),
           let decoded = try? JSONDecoder().decode(AIConfig.self, from: data) {
            self.aiConfig = decoded
        } else {
            self.aiConfig = AIConfig()
        }
    }

    public var selectedFindings: [Finding] {
        findings.filter { $0.isSelected && !$0.isBlockedBySafety }
    }

    public var selectedBytes: Int64 {
        selectedFindings.reduce(0) { $0 + $1.estimatedBytes }
    }

    public func findings(for risk: RiskLevel) -> [Finding] {
        findings.filter { $0.risk == risk }
    }

    public func runScan() async {
        guard !isScanning else { return }
        isScanning = true
        errorBanner = nil
        lastCleanupResults = []
        statusMessage = "Запускаю аудит..."

        let result = await orchestrator.runScan(aiConfig: nil) { [weak self] msg in
            Task { @MainActor in
                self?.statusMessage = msg
            }
        }

        self.report = result
        self.findings = result.findings
        self.currentPayload = orchestrator.previewAIPayload(for: result)
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        self.isScanning = false
        self.statusMessage = String(format: "Аудит завершён за %.1f сек (%d файлов)", result.durationSeconds, result.totalScannedFiles)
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
        statusMessage = isDryRun ? "Выполняю Dry-Run симуляцию..." : "Выполняю безопасную очистку..."

        let results = await orchestrator.executor.execute(findings: targets, dryRun: isDryRun)
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)

        let freed = results.filter(\.succeeded).reduce(Int64(0)) { $0 + $1.estimatedBytes }
        if isDryRun {
            statusMessage = "Dry-Run завершён: будет освобождено \(ByteFormat.string(freed, approximate: true))"
        } else {
            // Remove succeeded items from current list
            let succeededIDs = Set(results.filter(\.succeeded).map(\.findingId))
            findings.removeAll { succeededIDs.contains($0.id) }
            statusMessage = "Очищено \(succeededIDs.count) объектов (\(ByteFormat.string(freed, approximate: true)))"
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
}
