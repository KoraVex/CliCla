import Foundation
import AppIntents
import CliClaCore

@available(macOS 14.0, *)
struct CheckReclaimableSpaceIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Reclaimable Disk Space"
    static let description = IntentDescription("Runs a read-only CliCla disk audit and reports how much safe space can be freed.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let orchestrator = CliClaOrchestrator()
        let report = await orchestrator.runScan()
        let safeStr = ByteFormat.string(report.safeReclaimableBytes, approximate: true)
        let freeStr = ByteFormat.string(report.metrics.availableBytes)
        return .result(
            dialog: "CliCla: \(safeStr) safe to clean (Group A). Real free space: \(freeStr)."
        )
    }
}

@available(macOS 14.0, *)
struct OpenCliClaIntent: AppIntent {
    static let title: LocalizedStringResource = "Open CliCla Disk Audit"
    static let description = IntentDescription("Opens CliCla to review and safely clean macOS disk space.")
    static let openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        return .result()
    }
}

@available(macOS 14.0, *)
struct CliClaShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CheckReclaimableSpaceIntent(),
            phrases: [
                "Check reclaimable space with \(.applicationName)",
                "Scan disk with \(.applicationName)"
            ],
            shortTitle: "Check Disk Space",
            systemImageName: "sparkles.rectangle.stack"
        )
        AppShortcut(
            intent: OpenCliClaIntent(),
            phrases: [
                "Open \(.applicationName)"
            ],
            shortTitle: "Open CliCla",
            systemImageName: "internaldrive"
        )
    }
}
