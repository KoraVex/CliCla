import Foundation
import Darwin

/// Typed, safe cleanup executor with Dry-Run, Shell Script export, and Audit Logging.
/// Replaces naive `rm -rf` with:
/// - `MoveToTrash` (native macOS Trash with Put Back)
/// - `DirectUnlink` (`O_NOFOLLOW` safe traversal + `chflags nouchg` + `chmod u+w`)
/// - `NativeCommandAdapter` (`brew`, `xcrun simctl`, `tmutil`, `docker`, `brctl`)
/// - `LaunchdAdapter` (`launchctl bootout` + Trash plist)
public final class ActionExecutor: Sendable {
    private let safetyGuard: SafetyGuard
    let auditLogger: AuditLogger
    public let trashHistory: TrashHistory
    private let ignoreStore: IgnoreListStore

    public init(
        safetyGuard: SafetyGuard = SafetyGuard(),
        auditLogger: AuditLogger = AuditLogger(),
        ignoreStore: IgnoreListStore = IgnoreListStore()
    ) {
        self.safetyGuard = safetyGuard
        self.auditLogger = auditLogger
        self.trashHistory = TrashHistory(auditLogPath: auditLogger.logFilePath)
        self.ignoreStore = ignoreStore
    }

    /// `progress` gets the number of finished items. After a cancellation the rest stay untouched and have no result.
    public func execute(findings: [Finding], dryRun: Bool, token: ScanCancellationToken? = nil,
                        progress: (@Sendable (Int) -> Void)? = nil) async -> [CleanupItemResult] {
        await execute(findings: findings, dryRun: dryRun, token: token, progress: progress,
                      snapshot: ContextEnricher().snapshotOpenFiles)
    }

    public func scheduledTrash(_ item: Finding, approvals: Set<String>, dryRun: Bool) async -> [CleanupItemResult] {
        await execute(findings: [item], dryRun: dryRun, approvals: approvals,
                      snapshot: ContextEnricher().snapshotOpenFiles)
    }

    func execute(findings: [Finding], dryRun: Bool, approvals: Set<String>? = nil,
                 token: ScanCancellationToken? = nil, progress: (@Sendable (Int) -> Void)? = nil,
                 snapshot: () -> ContextEnricher.OpenFilesSnapshot) async -> [CleanupItemResult] {
        var results: [CleanupItemResult] = []
        var moved: [TrashRecord] = []
        let metrics = SystemMetricsCollector()
        let repositories = RepositoryMemo()
        // A move to the Trash can be undone and does not disturb a program that holds the file,
        // so neighbours in a batch share one list for a second. Permanent removal always gets a fresh one.
        var recent: (at: ContinuousClock.Instant, files: ContextEnricher.OpenFilesSnapshot)?
        func openFiles(_ action: ActionKind) -> ContextEnricher.OpenFilesSnapshot {
            if action == .moveToTrash, let recent, recent.at.duration(to: .now) < .seconds(1) { return recent.files }
            let files = snapshot()
            recent = (.now, files)
            return files
        }
        for raw in findings {
            if token?.isCancelled == true { break }
            var finding = safetyGuard.enforce(on: raw)
            let outcome: (Bool, String)
            var receipt: TrashReceipt?
            var delta: Int64?
            let action = finding.action
            if let reason = rejection(for: &finding, repositories: repositories, snapshot: { openFiles(action) }) {
                outcome = (false, reason)
            } else if let approvals, !ScheduledCachePolicy.allows(finding, approvals: approvals, ignored: ignoreStore) {
                outcome = (false, "Пропущено по условиям расписания.")
            } else if dryRun {
                outcome = (true, "[DRY-RUN] \(finding.action.displayName) → \(finding.path)")
            } else {
                let before = metrics.availableBytes()
                outcome = performAction(for: finding, receipt: &receipt)
                if let before, let after = metrics.availableBytes() { delta = after - before }
            }

            var result = CleanupItemResult(findingId: finding.id, path: finding.path, action: finding.action,
                dryRun: dryRun, succeeded: outcome.0, estimatedBytes: outcome.0 ? finding.estimatedBytes : 0,
                message: outcome.1, observedDelta: delta)
            result.receipt = receipt
            if let receipt { moved.append(TrashRecord(bytes: finding.estimatedBytes, receipt: receipt)) }
            results.append(result)
            await auditLogger.record(AuditEntry(dryRun: dryRun, path: finding.path,
                actionDescription: finding.action.displayName, risk: finding.risk, source: finding.source,
                estimatedBytes: result.estimatedBytes, succeeded: result.succeeded, message: result.message,
                observedDelta: delta))
            progress?(results.count)
            // Receipts are kept on disk along the way: quitting in the middle must not lose the way back.
            if moved.count >= 50 {
                await trashHistory.record(moved)
                moved = []
            }
        }
        await trashHistory.record(moved)
        return results
    }

    private func rejection(for finding: inout Finding, repositories: RepositoryMemo = RepositoryMemo(),
                           snapshot: () -> ContextEnricher.OpenFilesSnapshot) -> String? {
        if finding.isBlockedBySafety { return finding.warnings.last ?? "Заблокировано SafetyGuard." }
        if ignoreStore.isIgnored(finding.path) { return "Действие затрагивает исключённый путь." }
        if safetyGuard.isSnapshotCommand(finding) { return nil }
        guard let expected = finding.scannedIdentity else { return "Нет данных об исходном объекте." }
        if case let .nativeCommand(bin, _, _) = finding.action, bin.hasSuffix("/brew") {
            let cache = ShellRunner.run(executable: bin, arguments: ["--cache"])
            guard cache.exitCode == 0, cache.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == finding.path
            else { return "Не удалось подтвердить путь к кэшу Homebrew." }
            guard let preview = BrewPreview.run(bin), preview.digest == finding.previewDigest,
                  preview.bytes == finding.estimatedBytes else {
                return "План Homebrew изменился. Повторите сканирование."
            }
        }
        // Inspect the entire tree before any permission change or partial deletion.
        // Conservatively preserve repository roots, worktrees and nested checkouts.
        guard DirectUnlink.check(finding.path, expected: expected).0 else {
            finding.risk = .personal
            return "Объект изменился, содержит Git или недоступен для полной проверки."
        }
        // The age is measured again here: work may have resumed since the scan.
        let mayBeOldBuild = finding.source == .deterministicRule && finding.action == .moveToTrash
        let path = finding.path
        if ContextEnricher.protectedByRepository(path, memo: repositories,
                                                 isOldBuild: { mayBeOldBuild && ProjectArtifactsScanner.isOldBuild(path) }) {
            finding.risk = .personal
            return "Путь защищён Git. Проверьте индекс, локальные изменения и публикацию коммитов."
        }
        if finding.source == .userChoice {
            guard finding.action == .moveToTrash else { return "Неподдерживаемая команда или цель." }
        }
        if finding.source == .deterministicRule || finding.source == .userChoice {
            guard let node = DiskScanner().measurePath(finding.path) else {
                finding.risk = .personal
                return "Повторная проверка не подтвердила безопасность содержимого."
            }
            if let reason = ContentPolicy.refusal(node, source: finding.source, home: safetyGuard.homeDirectory) {
                finding.risk = .personal
                return reason
            }
        }
        if finding.path.contains("/build-tools/"), finding.path.hasSuffix("/gocache") {
            guard finding.action == .moveToTrash, finding.risk == .review, GoBuildCache.valid(finding.path) else {
                return "Структура кэша Go изменилась. Повторите проверку."
            }
        }
        if finding.source == .deterministicRule, MetalShaderCache.owner(of: finding.path) != nil,
           finding.path.contains("/var/folders/") {
            guard finding.action == .moveToTrash, MetalShaderCache.ready(finding.path) else {
                return "Программа запущена или формат кэша изменился. Закройте её и повторите проверку."
            }
        }
        if finding.path == NSHomeDirectory() + "/" + CacheCatalog.safari {
            guard CacheCatalog.browserReady(finding.path) else {
                return "Safari открыт или кэш изменился. Повторите проверку."
            }
        }
        if finding.path == NSHomeDirectory() + "/" + CacheCatalog.spotify,
           CacheCatalog.spotifyHasDownloads(home: NSHomeDirectory()) {
            return "В Spotify есть загрузки для работы без сети. Очистка может удалить и их."
        }
        if finding.source == .aiEstimate {
            guard let node = DiskScanner().measurePath(finding.path),
                  LocalEvidence(node, context: finding.context).reproducible else {
                return "Повторная проверка не подтвердила воспроизводимость данных."
            }
        }
        let openFiles = snapshot()
        guard !openFiles.openPaths.isEmpty else { return "Не удалось проверить открытые файлы." }
        // node_modules is also in use when a terminal or a dev server works anywhere in its project.
        let scope = finding.category == ProjectArtifactsScanner.category
            ? (finding.path as NSString).deletingLastPathComponent : finding.path
        if !openFiles.processesUsing(prefix: scope).isEmpty {
            finding.risk = .review
            return "Закройте приложения, использующие объект, и повторите проверку."
        }
        return nil
    }

    private func stillMatches(_ finding: Finding) -> Bool {
        guard !ignoreStore.isIgnored(finding.path) else { return false }
        if safetyGuard.isSnapshotCommand(finding) { return true }
        guard let expected = finding.scannedIdentity else { return false }
        return safetyGuard.isPathSafeToMutate(finding.path).safe && FileIdentity(path: finding.path) == expected
    }

    private func performAction(for finding: Finding, receipt: inout TrashReceipt?) -> (Bool, String) {
        guard stillMatches(finding) else { return (false, "Путь изменился.") }
        switch finding.action {
        case .moveToTrash:
            return trash(finding, receipt: &receipt)
        case .directUnlink:
            guard let expected = finding.scannedIdentity else { return (false, "Путь изменился.") }
            let (ok, error) = DirectUnlink.remove(finding.path, expected: expected)
            return (ok, error ?? "Удалено напрямую (O_NOFOLLOW).")
        case .nativeCommand(let executable, let arguments, let display):
            let out = ShellRunner.run(executable: executable, arguments: arguments, timeoutSeconds: 900)
            if out.exitCode == 0 { return (true, "Выполнено: \(display)") }
            if out.exitCode == ShellRunner.timedOut {
                return (false, "Команда не закончила работу за 15 минут и остановлена. Часть данных могла удалиться.")
            }
            return (false, "Ошибка (\(out.exitCode)): \(out.stderr.prefix(200))")
        case .launchdBootoutAndTrash(let label, let plistPath):
            guard !label.isEmpty, !label.contains("/"), !label.utf8.contains(0),
                  let data = FileManager.default.contents(atPath: plistPath),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  plist["Label"] as? String == label, stillMatches(finding) else {
                return (false, "Не удалось подтвердить метку агента.")
            }
            let unloaded = LaunchAgentsManager.unload(label)
            guard unloaded.ok else { return (false, "Ошибка launchctl bootout: \(unloaded.error.prefix(200))") }
            guard stillMatches(finding) else { return (false, "После выгрузки агента путь изменился.") }
            return trash(finding, receipt: &receipt)
        }
    }

    private func trash(_ finding: Finding, receipt: inout TrashReceipt?) -> (Bool, String) {
        let parent = FileIdentity(path: (finding.path as NSString).deletingLastPathComponent)
        var moved: NSURL?
        guard stillMatches(finding) else { return (false, "Путь изменился.") }
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: finding.path), resultingItemURL: &moved)
            if let path = moved?.path, let parent, let expected = finding.scannedIdentity {
                receipt = TrashReceipt(original: finding.path, trashed: path, expected: expected, parent: parent)
            }
            return (true, "Перемещено в Корзину.")
        } catch {
            return (false, "Ошибка переноса в Корзину: \(error.localizedDescription)")
        }
    }

    public func safeRecursiveUnlink(path: String) -> (Bool, String?) {
        var finding = safetyGuard.enforce(on: Finding(path: path, displayName: "DirectUnlink", category: "",
            estimatedBytes: 0, risk: .review, source: .unknown, explanation: "", consequence: "", action: .directUnlink))
        if let reason = rejection(for: &finding, snapshot: ContextEnricher().snapshotOpenFiles) {
            return (false, reason)
        }
        var unused: TrashReceipt?
        let (ok, message) = performAction(for: finding, receipt: &unused)
        return (ok, ok ? nil : message)
    }

    /// A static script cannot repeat live safety checks. Export an inert review report.
    public func exportShellScript(for findings: [Finding]) -> String {
        var lines = ["#!/bin/bash", "# CliCla — только для просмотра. Скрипт ничего не удаляет.", "set -eu"]
        for var finding in safetyGuard.enforce(on: findings) {
            guard rejection(for: &finding, snapshot: ContextEnricher().snapshotOpenFiles) == nil else { continue }
            let detail = "[\(finding.risk.rawValue)] \(finding.action.displayName) → \(finding.path)"
            let quoted = detail.replacingOccurrences(of: "'", with: "'\\''")
            lines.append("printf '%s\\n' '\(quoted)'")
        }
        return lines.joined(separator: "\n")
    }
}
