import Foundation
import CliClaCore

@main
struct CliClaCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let command = args.first ?? "scan"
        let orchestrator = CliClaOrchestrator()

        switch command {
        case "scan":
            await runScanCommand(orchestrator: orchestrator, args: args)
        case "payload-preview":
            await runPayloadPreview(orchestrator: orchestrator)
        case "export-script":
            await runExportScript(orchestrator: orchestrator, args: args)
        case "clean":
            await runCleanCommand(orchestrator: orchestrator, args: args)
        case "apps":
            runAppsCommand()
        case "agents":
            runAgentsCommand()
        case "doctor":
            await runDoctorCommand(orchestrator: orchestrator)
        case "diff":
            await runDiffCommand(orchestrator: orchestrator)
        case "history":
            await runHistory(orchestrator: orchestrator)
        case "-h", "--help", "help":
            printHelp()
        default:
            print("Неизвестная команда: \(command)\n")
            printHelp()
            exit(1)
        }
    }

    static func runScanCommand(orchestrator: CliClaOrchestrator, args: [String]) async {
        print("CliCla v0.9 — Аудит диска macOS (read-only)\n")
        let report = await orchestrator.runScan { status in
            print("  • \(status)")
        }

        print("\n=== Честные метрики APFS ===")
        print("  Всего на томе:            \(ByteFormat.string(report.metrics.totalBytes))")
        print("  Физически занято:         \(ByteFormat.string(report.metrics.physicallyUsedBytes))")
        print("  Доступно реально (df):    \(ByteFormat.string(report.metrics.availableBytes))")
        print("  Purgeable (macOS кэш):    \(ByteFormat.string(report.metrics.purgeableBytes))")
        print("  Снимки Time Machine:      \(report.metrics.localSnapshots.count) шт.")
        print("  Full Disk Access:         \(report.fullDiskAccessGranted ? "ДА" : "НЕТ (часть системных папок скрыта)")")
        print(String(format: "  Время сканирования:       %.2f сек (%d файлов)", report.durationSeconds, report.totalScannedFiles))

        print("\n=== Найденные объекты (по группам риска) ===")
        for risk in RiskLevel.allCases {
            let group = report.findings.filter { $0.risk == risk }
            guard !group.isEmpty else { continue }
            let sum = group.reduce(Int64(0)) { $0 + $1.estimatedBytes }
            print("\n[\(risk.title)] — \(group.count) шт., \(ByteFormat.string(sum, approximate: true))")
            for f in group {
                let badge = f.source == .aiEstimate ? "[AI] " : ""
                let warn = f.warnings.isEmpty ? "" : " ⚠️ \(f.warnings.joined(separator: "; "))"
                print("  • \(ByteFormat.string(f.estimatedBytes, approximate: f.isApproximateSize).padding(toLength: 10, withPad: " ", startingAt: 0)) \(badge)\(f.displayName) — \(f.path)\(warn)")
            }
        }

        if !report.grayZoneNodes.isEmpty {
            let graySum = report.grayZoneNodes.reduce(Int64(0)) { $0 + $1.allocatedBytes }
            print("\n=== Серая зона (>= 50 МБ, нераспознано правилами): \(report.grayZoneNodes.count) папок, \(ByteFormat.string(graySum, approximate: true)) ===")
            for node in report.grayZoneNodes.prefix(15) {
                print("  • \(ByteFormat.string(node.allocatedBytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(node.path)")
            }
            print("\nПодсказка: выполните `clicla payload-preview`, чтобы увидеть точный анонимизированный JSON для AI.")
        }
    }

    static func runPayloadPreview(orchestrator: CliClaOrchestrator) async {
        let report = await orchestrator.runScan()
        let payload = orchestrator.previewAIPayload(for: report)
        print("=== Payload Inspector (байт-в-байт JSON для AI) ===")
        print("Элементов в отправке: \(payload.items.count) | Заблокировано приватных путей: \(payload.blockedPathsCount) | Отредактировано PII-сегментов: \(payload.redactedSegmentsCount)\n")
        print(payload.exactJSONString)
    }

    static func runExportScript(orchestrator: CliClaOrchestrator, args: [String]) async {
        let report = await orchestrator.runScan()
        let onlySafe = !args.contains("--include-review")
        let target = report.findings.filter { onlySafe ? $0.risk == .safe : $0.risk != .personal }
        let script = orchestrator.executor.exportShellScript(for: target)
        print(script)
    }

    static func runCleanCommand(orchestrator: CliClaOrchestrator, args: [String]) async {
        let executeReal = args.contains("--execute")
        let dryRun = !executeReal
        let report = await orchestrator.runScan()
        let target = report.findings.filter { $0.risk == .safe && !$0.isBlockedBySafety }

        if target.isEmpty {
            print("Безопасных элементов Группы A для очистки не найдено.")
            return
        }

        print(dryRun ? "=== DRY-RUN (ничего не удаляется; добавьте --execute для реальной очистки Группы A) ===" : "=== ВЫПОЛНЕНИЕ ОЧИСТКИ (Группа A) ===")
        let results = await orchestrator.executor.execute(findings: target, dryRun: dryRun)
        var freed: Int64 = 0
        for r in results {
            let icon = r.succeeded ? "✓" : "✗"
            if r.succeeded { freed += r.estimatedBytes }
            print("  \(icon) [\(ByteFormat.string(r.estimatedBytes))] \(r.message)")
        }
        print("\nИтого \(dryRun ? "к освобождению (dry-run)" : "освобождено"): \(ByteFormat.string(freed, approximate: true))")
    }

    static func runHistory(orchestrator: CliClaOrchestrator) async {
        let entries = await orchestrator.auditLogger.readHistory(limit: 50)
        if entries.isEmpty {
            print("Журнал операций пуст.")
            return
        }
        print("=== Журнал операций CliCla (последние \(entries.count)) ===")
        let fmt = ISO8601DateFormatter()
        for e in entries {
            let tag = e.dryRun ? "[DRY-RUN]" : "[REAL]"
            let status = e.succeeded ? "OK" : "ERR"
            print("  \(fmt.string(from: e.timestamp)) \(tag) [\(status)] [\(e.risk.rawValue)] \(ByteFormat.string(e.estimatedBytes)) — \(e.path) (\(e.message))")
        }
    }

    static func runAppsCommand() {
        print("CliCla — Умный деинсталлятор (анализ .app + хвостов по CFBundleIdentifier)\n")
        let uninstaller = AppUninstaller()
        let apps = uninstaller.discoverInstalledApps()
        for app in apps.prefix(30) {
            let tailsCount = app.relatedPaths.count
            let tailsSize = app.relatedPaths.reduce(Int64(0)) { $0 + $1.bytes }
            let runningTag = app.isRunning ? " [ЗАПУЩЕНО]" : ""
            print("  • \(ByteFormat.string(app.totalBytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(app.name)\(runningTag) (app: \(ByteFormat.string(app.appBytes)), хвостов: \(tailsCount) / \(ByteFormat.string(tailsSize)))")
        }
    }

    static func runDiffCommand(orchestrator: CliClaOrchestrator) async {
        print("CliCla — Проверка роста папок относительно последнего SQLite-снимка...\n")
        let monitor = DiskMonitor(cacheStore: orchestrator.cacheStore)
        let deltas = await monitor.computeGrowthDiff(minGrowthBytes: 10 * 1024 * 1024)
        if deltas.isEmpty {
            print("Заметного роста папок (≥ 10 МБ) с прошлого сканирования не обнаружено.")
            return
        }
        for d in deltas.prefix(20) {
            print("  • +\(ByteFormat.string(d.deltaBytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(d.path) (стало \(ByteFormat.string(d.currentBytes)))")
        }
    }

    static func runAgentsCommand() {
        print("CliCla — Пользовательские LaunchAgents (~/Library/LaunchAgents)\n")
        let mgr = LaunchAgentsManager()
        let agents = mgr.listUserAgents()
        if agents.isEmpty {
            print("Агентов не найдено.")
            return
        }
        for a in agents {
            let status = !a.programExists ? "[БИТЫЙ]" : (a.isLoaded ? "[АКТИВЕН]" : "[ВЫКЛ]")
            print("  • \(status.padding(toLength: 10, withPad: " ", startingAt: 0)) \(a.label) → \(a.programPath ?? "—")")
        }
    }

    static func runDoctorCommand(orchestrator: CliClaOrchestrator) async {
        let metrics = orchestrator.metricsCollector.collectVolumeMetrics()
        let fda = orchestrator.metricsCollector.hasFullDiskAccess()
        let installedVer = CliClaVersion.installedOnDiskVersion() ?? "не установлено"
        let cachePath = await orchestrator.cacheStore.databasePath
        let auditPath = await orchestrator.auditLogger.logFilePath

        print("CliCla Doctor (диагностика окружения)\n")
        print("  • CLI версия:             v\(CliClaVersion.current)")
        print("  • /Applications/CliCla:   \(installedVer)")
        print("  • Full Disk Access:       \(fda ? "ДА" : "НЕТ")")
        print("  • Доступно реально (df):  \(ByteFormat.string(metrics.availableBytes)) / \(ByteFormat.string(metrics.totalBytes))")
        print("  • Purgeable:              \(ByteFormat.string(metrics.purgeableBytes)) (снимков TM: \(metrics.localSnapshots.count))")
        print("  • SQLite-кэш:             \(cachePath)")
        print("  • Audit Log:              \(auditPath)")
    }

    static func printHelp() {
        print("""
        CliCla v\(CliClaVersion.current) — AI-native macOS disk auditor & safe cleaner

        Команды:
          clicla scan                          Полный аудит диска (read-only) + 3 метрики APFS
          clicla apps                          Список приложений и всех их хвостов в ~/Library
          clicla agents                        Список LaunchAgents (подсвечивает битые)
          clicla diff                          Какие папки выросли с прошлого сканирования
          clicla doctor                        Диагностика окружения, FDA, кэша и версий
          clicla payload-preview               Показать байт-в-байт JSON для AI (после PII-санитизации)
          clicla export-script [--include-review]  Сгенерировать bash-скрипт для ручного запуска
          clicla clean [--execute]             Очистка Группы A (по умолчанию Dry-Run!)
          clicla history                       Показать журнал операций (audit.jsonl)
        """)
    }
}
