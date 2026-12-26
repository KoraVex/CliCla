import Foundation
import CliClaCore

private func t(_ ru: String, _ en: String) -> String { CLIText.t(ru, en) }
private func core(_ text: String) -> String { CLIText.core(text) }
private func label(_ freshness: Freshness?) -> String {
    guard let freshness else { return "" }
    let state = switch freshness.state {
    case .current: t("АКТУАЛЬНОЕ", "CURRENT")
    case .outdated: t("УСТАРЕЛО", "OUTDATED")
    case .unsure: t("НЕ УВЕРЕН", "NOT SURE")
    }
    return "[\(state)] \(core(freshness.reason))"
}

@main
struct CliClaCLI {
    static func main() async {
        CloudPolicy.keepFilesInCloud()
        CLIText.start()
        let args = CLIText.arguments()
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
            print(t("Неизвестная команда: \(command)\n", "Unknown command: \(command)\n"))
            printHelp()
            exit(1)
        }
    }

    static func runScanCommand(orchestrator: CliClaOrchestrator, args: [String]) async {
        print(t("CliCla v\(CliClaVersion.current) — Аудит диска macOS (read-only)\n", "CliCla v\(CliClaVersion.current) — macOS disk audit (read-only)\n"))
        let report = await orchestrator.runScan { status in
            print("  • \(core(status))")
        }

        print(t("\n=== Честные метрики APFS ===", "\n=== APFS metrics ==="))
        print(t("  Всего на томе:            \(ByteFormat.string(report.metrics.totalBytes))", "  Volume size:              \(ByteFormat.string(report.metrics.totalBytes))"))
        print(t("  Физически занято:         \(ByteFormat.string(report.metrics.physicallyUsedBytes))", "  Physically used:          \(ByteFormat.string(report.metrics.physicallyUsedBytes))"))
        print(t("  Доступно реально (df):    \(ByteFormat.string(report.metrics.availableBytes))", "  Really available (df):    \(ByteFormat.string(report.metrics.availableBytes))"))
        print(t("  Purgeable (macOS кэш):    \(ByteFormat.string(report.metrics.purgeableBytes))", "  Purgeable by macOS:       \(ByteFormat.string(report.metrics.purgeableBytes))"))
        print(t("  Снимки Time Machine:      \(report.metrics.localSnapshots.count) шт.", "  Time Machine snapshots:   \(report.metrics.localSnapshots.count)"))
        print(t("  Full Disk Access:         \(report.fullDiskAccessGranted ? "ДА" : "НЕТ (часть системных папок скрыта)")", "  Full Disk Access:         \(report.fullDiskAccessGranted ? "YES" : "NO (some system folders are hidden)")"))
        print(t("  Ошибок обхода:            \(report.inaccessibleCount ?? 0)", "  Unreadable items:         \(report.inaccessibleCount ?? 0)"))
        print(String(format: t("  Время сканирования:       %.2f сек (%d файлов)", "  Scan time:                %.2f s (%d files)"), report.durationSeconds, report.totalScannedFiles))

        print(t("\n=== Найденные объекты (по группам риска) ===", "\n=== Found items (by risk) ==="))
        for risk in RiskLevel.allCases {
            let group = report.findings.filter { $0.risk == risk }
            guard !group.isEmpty else { continue }
            let sum = group.estimatedFootprint
            print("\n[\(CLIText.risk(risk))] — \(group.count), \(ByteFormat.string(sum, approximate: true))")
            for f in group {
                let badge = f.source == .aiEstimate ? "[AI] " : ""
                let warn = f.warnings.isEmpty ? "" : " ⚠️ \(f.warnings.map(core).joined(separator: "; "))"
                print("  • \(CLIText.size(f.estimatedBytes, approximate: f.isApproximateSize)) \(badge)\(core(f.displayName)) — \(f.path)\(warn)")
                if !f.isBlockedBySafety, f.freshness != nil { print("      \(label(f.freshness))") }
                // The state is the whole point of these: what is finished and how to remove it.
                if ["Рабочие копии Git", "Резервные копии"].contains(f.category) {
                    print("      \(core(f.explanation)) \(core(f.consequence))")
                }
            }
        }

        if !report.grayZoneNodes.isEmpty {
            let graySum = report.grayZoneNodes.reduce(Int64(0)) { $0 + $1.allocatedBytes }
            print(t("\n=== Серая зона (>= 50 МБ, нераспознано правилами): \(report.grayZoneNodes.count) папок, \(ByteFormat.string(graySum, approximate: true)) ===", "\n=== Unrecognized folders (>= 50 MB): \(report.grayZoneNodes.count), \(ByteFormat.string(graySum, approximate: true)) ==="))
            for node in report.grayZoneNodes.prefix(15) {
                print("  • \(CLIText.size(node.allocatedBytes)) \(node.path)")
            }
            print(t("\nПодсказка: выполните `clicla payload-preview`, чтобы увидеть точный анонимизированный JSON для AI.", "\nHint: run `clicla payload-preview` to see the exact anonymized JSON for AI."))
        }
    }

    static func runPayloadPreview(orchestrator: CliClaOrchestrator) async {
        let report = await orchestrator.runScan()
        let payload = orchestrator.previewAIPayload(for: report)
        print(t("=== Payload Inspector (байт-в-байт JSON для AI) ===", "=== Payload Inspector (the exact JSON for AI) ==="))
        print(t("Элементов в отправке: \(payload.items.count) | Заблокировано приватных путей: \(payload.blockedPathsCount) | Отредактировано PII-сегментов: \(payload.redactedSegmentsCount)\n", "Items to send: \(payload.items.count) | Private paths blocked: \(payload.blockedPathsCount) | Personal segments redacted: \(payload.redactedSegmentsCount)\n"))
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
            print(t("Безопасных элементов Группы A для очистки не найдено.", "No safe items to clean."))
            return
        }

        print(dryRun ? t("=== DRY-RUN (ничего не удаляется; добавьте --execute для реальной очистки Группы A) ===", "=== DRY-RUN (nothing is removed; add --execute to clean the safe items) ===") : t("=== ВЫПОЛНЕНИЕ ОЧИСТКИ (Группа A) ===", "=== CLEANING (safe items) ==="))
        let results = await orchestrator.executor.execute(findings: target, dryRun: dryRun)
        let ids = Set(results.filter(\.succeeded).map(\.findingId))
        for r in results {
            let icon = r.succeeded ? "✓" : "✗"
            if let delta = r.observedDelta { print(t("  Δ свободного места ", "  Δ free space ") + ByteFormat.delta(delta)) }
            print("  \(icon) [\(ByteFormat.string(r.estimatedBytes))] \(core(r.message))")
        }
        let size = target.filter { ids.contains($0.id) }.estimatedFootprint
        print(t("\nОбъём объектов: \(ByteFormat.string(size, approximate: true)). Корзина сохраняет данные. На изменение места влияет фоновая запись.", "\nSize of the items: \(ByteFormat.string(size, approximate: true)). Items in the Trash still take up space. Background writes affect free space."))
    }

    static func runHistory(orchestrator: CliClaOrchestrator) async {
        let entries = await orchestrator.auditLogger.readHistory(limit: 50)
        if entries.isEmpty {
            print(t("Журнал операций пуст.", "The audit log is empty."))
            return
        }
        print(t("=== Журнал операций CliCla (последние \(entries.count)) ===", "=== CliCla audit log (last \(entries.count)) ==="))
        let fmt = ISO8601DateFormatter()
        for e in entries {
            let tag = e.dryRun ? "[DRY-RUN]" : "[REAL]"
            let status = e.succeeded ? "OK" : "ERR"
            print("  \(fmt.string(from: e.timestamp)) \(tag) [\(status)] [\(e.risk.rawValue)] \(ByteFormat.string(e.estimatedBytes)) — \(e.path) (\(core(e.message)))")
        }
    }

    static func runLargeCommand(args: [String]) {
        let minMB = args.dropFirst().compactMap { Int($0) }.first ?? 50
        print(t("CliCla — Крупные и старые файлы (≥ \(minMB) МБ, 100% локально)\n", "CliCla — Large and old files (≥ \(minMB) MB, fully local)\n"))
        let scanner = LargeFilesScanner()
        let items = scanner.scan(minBytes: Int64(max(1, minMB)) * 1024 * 1024)
        if items.isEmpty {
            print(t("Файлов ≥ \(minMB) МБ не найдено.", "No files ≥ \(minMB) MB."))
            return
        }
        for rec in items.prefix(30) {
            print("  • \(CLIText.size(rec.allocatedBytes)) [\(rec.category.rawValue)] (\(rec.ageDays)d) \(rec.path)")
        }
    }

    static func runDuplicatesCommand() {
        print(t("CliCla — Поиск точных дубликатов (SHA-256, 100% локально)\n", "CliCla — Exact duplicates (SHA-256, fully local)\n"))
        let scanner = DuplicatesScanner()
        let groups = scanner.scan()
        if groups.isEmpty {
            print(t("Точных дубликатов (≥ 1 МБ) не найдено.", "No exact duplicates (≥ 1 MB)."))
            return
        }
        let totalSave = groups.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        print(t("Найдено групп: \(groups.count) | Потенциальная экономия: \(ByteFormat.string(totalSave))\n", "Groups: \(groups.count) | Possible savings: \(ByteFormat.string(totalSave))\n"))
        for g in groups.prefix(20) {
            print(t("  [\(ByteFormat.string(g.fileSizeBytes)) × \(g.files.count)] (экономия \(ByteFormat.string(g.reclaimableBytes)))", "  [\(ByteFormat.string(g.fileSizeBytes)) × \(g.files.count)] (saves \(ByteFormat.string(g.reclaimableBytes)))"))
            for f in g.files {
                let tag = f.isSuggestedKeep ? "[KEEP]" : "[COPY]"
                print("    \(tag) \(f.path)")
            }
        }
    }

    static func runModelsCommand(orchestrator: CliClaOrchestrator) {
        print(t("CliCla — Локальные AI-модели (Ollama / LM Studio / HuggingFace)\n", "CliCla — Local AI models (Ollama / LM Studio / HuggingFace)\n"))
        let scanner = LocalAIModelsScanner()
        let models = scanner.scan(scanner: orchestrator.scanner)
        if models.isEmpty {
            print(t("Локальных AI-моделей не найдено.", "No local AI models."))
            return
        }
        for m in models {
            print("  • \(CLIText.size(m.allocatedBytes)) [\(m.runtime.rawValue)] \(m.name) — \(m.path)")
        }
    }

    static func runVMsCommand(orchestrator: CliClaOrchestrator) {
        print(t("CliCla — Локальные виртуальные машины (Parallels, UTM, VMware, VirtualBox, Tart, Docker)\n", "CliCla — Local virtual machines (Parallels, UTM, VMware, VirtualBox, Tart, Docker)\n"))
        let openFiles = orchestrator.enricher.snapshotOpenFiles()
        let scanner = VMImagesScanner()
        let vms = scanner.scan(scanner: orchestrator.scanner, openFiles: openFiles)
        if vms.isEmpty {
            print(t("Образов виртуальных машин (≥ 50 МБ) не найдено.", "No virtual machine images (≥ 50 MB)."))
            return
        }
        for vm in vms {
            let tag = vm.isRunning ? t(" [ЗАПУЩЕНА]", " [RUNNING]") : ""
            print("  • \(CLIText.size(vm.allocatedBytes, approximate: true)) [\(vm.hypervisor.rawValue)] \(vm.name)\(tag) — \(vm.path)")
        }
    }

    static func runProjectsCommand(orchestrator: CliClaOrchestrator) {
        print(t("CliCla — Сборочные артефакты проектов (node_modules, target, .venv, .build, Pods, .next)\n", "CliCla — Project build folders (node_modules, target, .venv, .build, Pods, .next)\n"))
        let openFiles = orchestrator.enricher.snapshotOpenFiles()
        let scanner = ProjectArtifactsScanner()
        let items = scanner.scan(scanner: orchestrator.scanner, openFiles: openFiles)
        if items.isEmpty {
            print(t("Крупных папок сборки (≥ 20 МБ) не найдено.", "No large build folders (≥ 20 MB)."))
            return
        }
        for rec in items.prefix(30) {
            let activeTag = rec.isActive ? t(" [АКТИВЕН: \(rec.activeProcesses.prefix(2).joined(separator: ", "))]", " [ACTIVE: \(rec.activeProcesses.prefix(2).joined(separator: ", "))]") : t(" (неактивен \(rec.inactiveDays)d)", " (idle \(rec.inactiveDays)d)")
            print("  • \(CLIText.size(rec.allocatedBytes)) [\(rec.ecosystem)] \(rec.projectName)/\(rec.artifactName)\(activeTag) — \(rec.artifactPath)")
            print("      \(rec.isProtected ? t("[ЗАЩИЩЕНО] ", "[PROTECTED] ") : "")\(label(rec.freshness))")
        }
    }

    static func runAppsCommand() {
        print(t("CliCla — Умный деинсталлятор (анализ .app + хвостов по CFBundleIdentifier)\n", "CliCla — Apps and their related files\n"))
        let uninstaller = AppUninstaller()
        let apps = uninstaller.discoverInstalledApps()
        for app in apps.prefix(30) {
            let tailsCount = app.relatedPaths.count
            let tailsSize = app.relatedPaths.reduce(Int64(0)) { $0 + $1.bytes }
            let runningTag = app.isRunning ? t(" [ЗАПУЩЕНО]", " [RUNNING]") : ""
            print("  • \(CLIText.size(app.totalBytes)) \(app.name)\(runningTag) (app: \(ByteFormat.string(app.appBytes)), \(t("связанных файлов", "related files")): \(tailsCount) / \(ByteFormat.string(tailsSize)))")
        }
    }

    static func runDiffCommand(orchestrator: CliClaOrchestrator) async {
        print(t("CliCla — Проверка роста папок относительно последнего SQLite-снимка...\n", "CliCla — Folder growth since the last scan…\n"))
        let monitor = DiskMonitor(cacheStore: orchestrator.cacheStore)
        let deltas = await monitor.computeGrowthDiff(minGrowthBytes: 10 * 1024 * 1024)
        if deltas.isEmpty {
            print(t("Заметного роста папок (≥ 10 МБ) с прошлого сканирования не обнаружено.", "No folder grew by 10 MB or more since the last scan."))
            return
        }
        for d in deltas.prefix(20) {
            print("  • +\(CLIText.size(d.deltaBytes)) \(d.path) (\(t("стало", "now")) \(ByteFormat.string(d.currentBytes)))")
        }
    }

    static func runAgentsCommand() {
        print(t("CliCla — Пользовательские LaunchAgents (~/Library/LaunchAgents)\n", "CliCla — User LaunchAgents (~/Library/LaunchAgents)\n"))
        let mgr = LaunchAgentsManager()
        let agents = mgr.listUserAgents()
        if agents.isEmpty {
            print(t("Агентов не найдено.", "No agents."))
            return
        }
        for a in agents {
            let status = !a.programExists ? t("[БИТЫЙ]", "[BROKEN]") : (a.isLoaded ? t("[АКТИВЕН]", "[ACTIVE]") : t("[ВЫКЛ]", "[OFF]"))
            print("  • \(status.padding(toLength: 10, withPad: " ", startingAt: 0)) \(a.label) → \(a.programPath ?? "—")")
        }
    }

    static func runDoctorCommand(orchestrator: CliClaOrchestrator) async {
        let metrics = orchestrator.metricsCollector.collectVolumeMetrics()
        let fda = orchestrator.metricsCollector.hasFullDiskAccess()
        let installedVer = CliClaVersion.installedOnDiskVersion() ?? t("не установлено", "not installed")
        let cachePath = await orchestrator.cacheStore.databasePath
        let auditPath = await orchestrator.auditLogger.logFilePath

        print(t("CliCla Doctor (диагностика окружения)\n", "CliCla Doctor (environment check)\n"))
        print(t("  • CLI версия:             v\(CliClaVersion.current)", "  • CLI version:            v\(CliClaVersion.current)"))
        print("  • /Applications/CliCla:   \(installedVer)")
        print(t("  • Full Disk Access:       \(fda ? "ДА" : "НЕТ")", "  • Full Disk Access:       \(fda ? "YES" : "NO")"))
        print(t("  • Доступно реально (df):  \(ByteFormat.string(metrics.availableBytes)) / \(ByteFormat.string(metrics.totalBytes))", "  • Really available (df):  \(ByteFormat.string(metrics.availableBytes)) / \(ByteFormat.string(metrics.totalBytes))"))
        print(t("  • Purgeable:              \(ByteFormat.string(metrics.purgeableBytes)) (снимков TM: \(metrics.localSnapshots.count))", "  • Purgeable:              \(ByteFormat.string(metrics.purgeableBytes)) (TM snapshots: \(metrics.localSnapshots.count))"))
        print(t("  • SQLite-кэш:             \(cachePath)", "  • SQLite cache:           \(cachePath)"))
        print("  • Audit Log:              \(auditPath)")
    }

    static func printHelp() {
        print("CliCla v\(CliClaVersion.current) — " + t("аудит диска macOS и осторожная очистка", "macOS disk audit and careful cleanup") + "\n")
        print(t("Команды:", "Commands:"))
        let commands = [
            ("scan", t("Полный аудит диска, ничего не удаляет", "Full disk audit, removes nothing")),
            ("large [minMB]", t("Крупные и старые файлы в личных папках", "Large and old files in personal folders")),
            ("duplicates", t("Точные дубликаты (SHA-256)", "Exact duplicates (SHA-256)")),
            ("projects", t("Папки сборки проектов", "Project build folders")),
            ("models", t("Локальные ИИ-модели", "Local AI models")),
            ("vms", t("Образы виртуальных машин", "Virtual machine images")),
            ("apps", t("Программы и связанные с ними файлы", "Apps and their related files")),
            ("agents", t("Автозагрузка, включая сломанную", "Startup agents, including broken ones")),
            ("diff", t("Какие папки выросли с прошлой проверки", "Folders that grew since the last scan")),
            ("doctor", t("Версии, доступ к диску и пути данных", "Versions, disk access and data paths")),
            ("payload-preview", t("Точный JSON, который увидит ИИ", "The exact JSON AI would see")),
            ("export-script [--include-review]", t("План очистки в виде bash, без удаления", "Cleanup plan as bash, removes nothing")),
            ("clean [--execute]", t("Очистка безопасного; без --execute только показ", "Clean safe items; shows only without --execute")),
            ("history", t("Журнал операций", "Audit log"))
        ]
        for (name, about) in commands {
            print("  clicla " + name.padding(toLength: 34, withPad: " ", startingAt: 0) + about)
        }
        print("\n  --lang ru|en  " + t("Язык вывода", "Output language"))
    }
}
