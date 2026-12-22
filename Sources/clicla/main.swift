import Foundation
import CliClaCore

@main
struct CliClaCLI {
    static func main() async {
        CloudPolicy.keepFilesInCloud()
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
        case "large":
            runLargeCommand(args: args)
        case "duplicates":
            runDuplicatesCommand()
        case "projects":
            runProjectsCommand(orchestrator: orchestrator)
        case "models":
            runModelsCommand(orchestrator: orchestrator)
        case "vms":
            runVMsCommand(orchestrator: orchestrator)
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
        print("CliCla v\(CliClaVersion.current) — Аудит диска macOS (read-only)\n")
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
        print("  Ошибок обхода:            \(report.inaccessibleCount ?? 0)")
        print(String(format: "  Время сканирования:       %.2f сек (%d файлов)", report.durationSeconds, report.totalScannedFiles))

        print("\n=== Найденные объекты (по группам риска) ===")
        for risk in RiskLevel.allCases {
            let group = report.findings.filter { $0.risk == risk }
            guard !group.isEmpty else { continue }
            let sum = group.estimatedFootprint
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
        let ids = Set(results.filter(\.succeeded).map(\.findingId))
        for r in results {
            let icon = r.succeeded ? "✓" : "✗"
            if let delta = r.observedDelta { print("  Δ свободного места " + ByteFormat.delta(delta)) }
            print("  \(icon) [\(ByteFormat.string(r.estimatedBytes))] \(r.message)")
        }
        let size = target.filter { ids.contains($0.id) }.estimatedFootprint
        print("\nОбъём объектов: \(ByteFormat.string(size, approximate: true)). Корзина сохраняет данные. На изменение места влияет фоновая запись.")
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

    static func runLargeCommand(args: [String]) {
        let minMB = args.dropFirst().compactMap { Int($0) }.first ?? 50
        print("CliCla — Крупные и старые файлы (≥ \(minMB) МБ, 100% локально)\n")
        let scanner = LargeFilesScanner()
        let items = scanner.scan(minBytes: Int64(max(1, minMB)) * 1024 * 1024)
        if items.isEmpty {
            print("Файлов ≥ \(minMB) МБ не найдено.")
            return
        }
        for rec in items.prefix(30) {
            print("  • \(ByteFormat.string(rec.allocatedBytes).padding(toLength: 10, withPad: " ", startingAt: 0)) [\(rec.category.rawValue)] (\(rec.ageDays)d) \(rec.path)")
        }
    }

    static func runDuplicatesCommand() {
        print("CliCla — Поиск точных дубликатов (SHA-256, 100% локально)\n")
        let scanner = DuplicatesScanner()
        let groups = scanner.scan()
        if groups.isEmpty {
            print("Точных дубликатов (≥ 1 МБ) не найдено.")
            return
        }
        let totalSave = groups.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        print("Найдено групп: \(groups.count) | Потенциальная экономия: \(ByteFormat.string(totalSave))\n")
        for g in groups.prefix(20) {
            print("  [\(ByteFormat.string(g.fileSizeBytes)) × \(g.files.count)] (экономия \(ByteFormat.string(g.reclaimableBytes)))")
            for f in g.files {
                let tag = f.isSuggestedKeep ? "[KEEP]" : "[COPY]"
                print("    \(tag) \(f.path)")
            }
        }
    }

    static func runModelsCommand(orchestrator: CliClaOrchestrator) {
        print("CliCla — Локальные AI-модели (Ollama / LM Studio / HuggingFace)\n")
        let scanner = LocalAIModelsScanner()
        let models = scanner.scan(scanner: orchestrator.scanner)
        if models.isEmpty {
            print("Локальных AI-моделей не найдено.")
            return
        }
        for m in models {
            print("  • \(ByteFormat.string(m.allocatedBytes).padding(toLength: 10, withPad: " ", startingAt: 0)) [\(m.runtime.rawValue)] \(m.name) — \(m.path)")
        }
    }

    static func runVMsCommand(orchestrator: CliClaOrchestrator) {
        print("CliCla — Локальные виртуальные машины (Parallels, UTM, VMware, VirtualBox, Tart, Docker)\n")
        let openFiles = orchestrator.enricher.snapshotOpenFiles()
        let scanner = VMImagesScanner()
        let vms = scanner.scan(scanner: orchestrator.scanner, openFiles: openFiles)
        if vms.isEmpty {
            print("Образов виртуальных машин (≥ 50 МБ) не найдено.")
            return
        }
        for vm in vms {
            let tag = vm.isRunning ? " [ЗАПУЩЕНА]" : ""
            print("  • \(ByteFormat.string(vm.allocatedBytes, approximate: true).padding(toLength: 10, withPad: " ", startingAt: 0)) [\(vm.hypervisor.rawValue)] \(vm.name)\(tag) — \(vm.path)")
        }
    }

    static func runProjectsCommand(orchestrator: CliClaOrchestrator) {
        print("CliCla — Сборочные артефакты проектов (node_modules, target, .venv, .build, Pods, .next)\n")
        let openFiles = orchestrator.enricher.snapshotOpenFiles()
        let scanner = ProjectArtifactsScanner()
        let items = scanner.scan(scanner: orchestrator.scanner, openFiles: openFiles)
        if items.isEmpty {
            print("Крупных папок сборки (≥ 20 МБ) не найдено.")
            return
        }
        for rec in items.prefix(30) {
            let activeTag = rec.isActive ? " [АКТИВЕН: \(rec.activeProcesses.prefix(2).joined(separator: ", "))]" : " (неактивен \(rec.inactiveDays)d)"
            print("  • \(ByteFormat.string(rec.allocatedBytes).padding(toLength: 10, withPad: " ", startingAt: 0)) [\(rec.ecosystem)] \(rec.projectName)/\(rec.artifactName)\(activeTag) — \(rec.artifactPath)")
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
          clicla large [minMB]                 Крупные и старые файлы в личных папках (локально)
          clicla duplicates                    Поиск точных побайтовых дубликатов (SHA-256)
          clicla projects                      Сборочные папки проектов (node_modules, target, .venv, .build)
          clicla models                        Локальные AI-модели (Ollama, LM Studio, HuggingFace)
          clicla vms                           Образы виртуальных машин (Parallels, UTM, VMware, Docker)
          clicla apps                          Список приложений и всех их хвостов в ~/Library
          clicla agents                        Список LaunchAgents (подсвечивает битые)
          clicla diff                          Какие папки выросли с прошлого сканирования
          clicla doctor                        Диагностика окружения, FDA, кэша и версий
          clicla payload-preview               Показать байт-в-байт JSON для AI (после PII-санитизации)
          clicla export-script [--include-review]  Показать план в bash без удаления
          clicla clean [--execute]             Очистка Группы A (по умолчанию Dry-Run!)
          clicla history                       Показать журнал операций (audit.jsonl)
        """)
    }
}
