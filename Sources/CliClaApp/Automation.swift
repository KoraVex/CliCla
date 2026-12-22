import SwiftUI
import CliClaCore

struct CacheSchedule: Codable, Equatable {
    var days = 0
    var paths = Set<String>()
    var last = Date()
    var due: Bool { isDue(at: Date()) }
    func isDue(at now: Date) -> Bool {
        [1,7,30].contains(days) && now.timeIntervalSince(last) >= Double(days) * 86400
    }
    static func nextDelay(due: Bool, completed: Bool) -> Int { due && !completed ? 60 : 900 }
    static var current: Self {
        get { load(from: .standard) }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "cacheSchedule.confirmed.v2") }
    }
    static func load(from defaults: UserDefaults) -> Self {
        let key = "cacheSchedule.confirmed.v2"
        if let data = defaults.data(forKey: key) {
            return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self(last: .distantPast)
        }
        // Previous approvals were gated by the removed global switch.
        guard let data = defaults.data(forKey: "cacheSchedule"),
              let old = try? JSONDecoder().decode(Self.self, from: data) else { return Self(last: .distantPast) }
        let scanOnly = Self(days: old.days, paths: [], last: old.last)
        defaults.set(try? JSONEncoder().encode(scanOnly), forKey: key)
        if !old.paths.isEmpty { defaults.set(true, forKey: "scheduleNeedsReview") }
        return scanOnly
    }

}

extension CleanerViewModel {
    func startSchedule() {
        guard scheduleTask == nil else { return }
        scheduleTask = Task { [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                self?.checkScheduledReminderIfDue()
                let due = CacheSchedule.current.due
                let completed = await self?.tickSchedule() ?? false
                try? await Task.sleep(for: .seconds(CacheSchedule.nextDelay(due: due, completed: completed)))
            }
        }
    }

    @discardableResult
    func tickSchedule(preview: Bool = false, inventoryOnly: Bool = false, trial: Set<String>? = nil) async -> Bool {
        guard fileQuestion == nil, !scheduleBusy, !isScanning, !isCleaning, !isAnalyzingAI, pendingCleanup == nil else { return false }
        scheduleBusy = true
        defer { scheduleBusy = false }
        let defaults = UserDefaults.standard
        if trial == nil && !preview && defaults.bool(forKey: "watchRemoved") {
            let previous = Set(defaults.stringArray(forKey: "seenApplications") ?? [])
            let state = await Task.detached(priority: .utility) { Self.inventory(previous) }.value
            if defaults.bool(forKey: "watchRemoved"), let state {
                defaults.set(Array(previous.union(state.0)), forKey: "seenApplications")
                leftoverPaths = state.1.filter { !orchestrator.ignoreStore.isIgnored($0) }
            }
        }
        guard !inventoryOnly else { return true }
        var config = CacheSchedule.current
        guard preview || trial != nil || config.due else { return false }
        guard exclusionsReady() else { return false }
        let simulate = trial != nil
        let approvals = trial ?? config.paths
        let report = await orchestrator.runCacheScan(token: ScanCancellationToken())
        let items = report.findings.filter(ScheduledCachePolicy.candidate)
        if preview {
            let statuses = await Task.detached(priority: .utility) {
                items.map { ($0.path, ScheduledCachePolicy.readiness($0)) }
            }.value
            readinessByPath = Dictionary(statuses, uniquingKeysWith: { first, _ in first })
            schedulePreview = items
        }
        let allowed = items.filter { approvals.contains($0.path) }
        var results = [CleanupItemResult]()
        if !preview {
            guard config == CacheSchedule.current, !Task.isCancelled, !isScanning, !isCleaning,
                  !isAnalyzingAI, pendingCleanup == nil, fileQuestion == nil else { return false }
            if !allowed.isEmpty {
                isCleaning = true
                defer { isCleaning = false }
                for item in allowed {
                    guard !Task.isCancelled, config == CacheSchedule.current else { break }
                    results += await orchestrator.executor.scheduledTrash(item, approvals: approvals, dryRun: simulate)
                }
                if !results.isEmpty {
                    if !simulate {
                        lastCleanupResults = results
                        await refreshTrashSize()
                    }
                    auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
                }
            }
            guard config == CacheSchedule.current, !Task.isCancelled else { return false }
            if trial == nil {
                config.last = Date()
                CacheSchedule.current = config
            }
        }
        let count = report.findings.filter { !$0.isBlockedBySafety && $0.risk != .personal }.count
        let passed = results.filter(\.succeeded).count
        let skipped = max(0, approvals.count - passed)
        let amount = ByteFormat.string(results.filter(\.succeeded).reduce(0) { $0 + $1.estimatedBytes })
        let summary: String
        if preview {
            summary = L10n.t("Найдено кэшей: \(count). Подходят для расписания: \(items.count)", "Caches found: \(count). Suitable for the schedule: \(items.count)", lang: language)
        } else if simulate {
            summary = L10n.t("Пробный запуск · прошли проверку \(passed) (\(amount)) · пропущено \(skipped) · ничего не перемещено",
                             "Test run · passed \(passed) (\(amount)) · skipped \(skipped) · nothing moved", lang: language)
        } else {
            summary = L10n.t("Проверено \(count) · в Корзину \(passed) (\(amount)) · пропущено \(skipped)",
                             "Checked \(count) · trashed \(passed) (\(amount)) · skipped \(skipped)", lang: language)
        }
        let status = "\(Date().formatted()) · " + summary
        if preview || trial != nil {
            schedulePreviewStatus = status
        } else {
            scheduleStatus = status
            defaults.set(status, forKey: "scheduleStatus.v2")
        }
        return true
    }

    nonisolated static func inventory(_ previous: Set<String>) -> (Set<String>, [String])? {
        let home = NSHomeDirectory()
        let fm = FileManager.default
        var ids = Set<String>()
        for dir in ["/Applications", home + "/Applications"] {
            if dir != "/Applications" && !fm.fileExists(atPath: dir) { continue }
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return nil }
            for name in names where name.hasSuffix(".app") {
                let info = dir + "/" + name + "/Contents/Info.plist"
                guard let data = fm.contents(atPath: info),
                      let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String:Any],
                      let id = dict["CFBundleIdentifier"] as? String, validID(id) else { continue }
                ids.insert(id)
            }
        }
        var paths = [String]()
        for id in previous.subtracting(ids) where validID(id) {
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil else { continue }
            for root in ["/Library/Caches/", "/Library/Logs/"] {
                let path = home + root + id
                guard let resolved = realpath(path, nil) else { continue }
                defer { free(resolved) }
                if path == String(cString: resolved) { paths.append(path) }
            }
        }
        return (ids, paths.sorted())
    }

    nonisolated static func validID(_ id: String) -> Bool {
        !id.lowercased().hasPrefix("com.apple.") && id.lowercased() != "com.clicla.app" &&
            id.wholeMatch(of: /[a-zA-Z0-9_-]+(\.[a-zA-Z0-9_-]+)+/) != nil
    }
}

struct AutomationView: View {
    @Bindable var vm: CleanerViewModel
    @State private var days = max(1, CacheSchedule.current.days)
    @State private var chosen = Set<String>()
    @State private var confirm = false
    @State private var didPreview = false
    @AppStorage("scheduleNeedsReview") private var needsReview = false
    @AppStorage("watchRemoved") private var watch = false
    @AppStorage("cacheSchedule.confirmed.v2") private var settings = Data()
    private func t(_ ru: String, _ en: String) -> String { L10n.t(ru, en, lang: vm.language) }
    private var active: CacheSchedule { (try? JSONDecoder().decode(CacheSchedule.self, from: settings)) ?? CacheSchedule() }
    private func reason(_ path: String) -> String {
        switch vm.readinessByPath[path] {
        case .eligible: return t("Условия выполнены. Перед переносом будет повторная проверка.", "Eligible now. Checked again before moving.")
        case .running: return t("Приложение открыто", "App is running")
        case .recentOrUnknown: return t("Недавняя активность или неизвестный состав", "Recent activity or unrecognized files")
        default: return t("Не удалось подтвердить владельца или состояние папки", "Owner or folder could not be verified")
        }
    }
    var body: some View {
        NeoPanel(title: t("КЭШИ ПО РАСПИСАНИЮ", "SCHEDULED CACHES"), padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text(t("Работает, пока CliCla открыта. Если папки не выбраны, CliCla только проверяет и ничего не удаляет.", "Works while CliCla is open. With no folders selected it only scans and removes nothing."))
                if needsReview {
                    Text(t("Прежнее расписание только проверяет диск. Выберите папки заново и подтвердите перенос в Корзину.", "Your previous schedule now scans only. Select folders again and confirm automatic transfers to Trash.")).bold()
                }
                if active.days == 0 { Text(t("Расписание выключено", "Schedule off")).bold() }
                if active.days > 0 {
                    Text(t("Следующая проверка", "Next check") + " · " + active.last.addingTimeInterval(Double(active.days)*86400).formatted())
                    ForEach(active.paths.sorted(), id: \.self) { Text($0).font(NeoTheme.micro(11)) }
                }
                HStack(spacing: 10) {
                    Text(t("Проверять раз в", "Check every")).font(NeoTheme.label(11)).foregroundStyle(NeoTheme.inkMuted)
                    NeoSegments(options: [1, 7, 30].map { ($0, "\($0) " + t("дн.", $0 == 1 ? "day" : "days")) }, selection: $days)
                }
                Text(t("Подходят только кэши графики и кода закрытых программ, которые не менялись 7 дней. Если в папке есть незнакомые файлы, CliCla её не трогает.", "Only graphics and code caches of closed apps that have not changed for 7 days. A folder with unknown files is left alone."))
                HStack {
                    NeoButton(title: t("Найти кэши", "Find caches"), compact: true) {
                        chosen.removeAll()
                        Task {
                            didPreview = await vm.tickSchedule(preview: true)
                        }
                    }.disabled(vm.isScanning || vm.isCleaning || vm.isAnalyzingAI || vm.scheduleBusy)
                    NeoButton(title: t("Пробный запуск", "Test run"), compact: true) {
                        let draft = chosen
                        Task { await vm.tickSchedule(trial: draft) }
                    }.disabled(!didPreview || vm.scheduleBusy || vm.isCleaning || vm.isScanning)
                    NeoButton(title: t("Сохранить…", "Save…"), compact: true) { confirm = true }
                        .disabled(!didPreview || vm.scheduleBusy || days == 0 || !chosen.isSubset(of: Set(vm.schedulePreview.map(\.path))))
                    if active.days > 0 {
                        NeoButton(title: t("Отключить", "Disable"), compact: true) {
                            CacheSchedule.current = CacheSchedule()
                            needsReview = false
                            days = 1
                            didPreview = false
                            chosen.removeAll()
                        }
                    }
                    if vm.scheduleBusy { NeoSpinner() }
                }
                if !vm.scheduleStatus.isEmpty {
                    Text(t("Последний запуск · ", "Last run · ") + vm.scheduleStatus).font(NeoTheme.micro(11))
                }
                if didPreview { Text(vm.schedulePreviewStatus).font(NeoTheme.micro(11)) }
                if didPreview && vm.schedulePreview.isEmpty {
                    Text(t("Подходящих кэшей нет. Можно сохранить расписание только для проверки.", "No suitable caches. You can save a scan-only schedule.")).font(NeoTheme.micro(11))
                }
                ForEach(vm.schedulePreview) { item in
                    NeoCheckRow(title: item.title(vm.language) + " · " + ByteFormat.string(item.estimatedBytes), isOn: Binding(get: { chosen.contains(item.path) }, set: {
                        if $0 { chosen.insert(item.path) } else { chosen.remove(item.path) }
                    }))
                    .help(item.path)
                    .disabled(vm.scheduleBusy || !didPreview)
                    Text(reason(item.path)).font(NeoTheme.micro(11)).foregroundStyle(NeoTheme.inkMuted)
                }
            }
        }
        .neoConfirm(t("Заменить расписание?", "Replace schedule?"), isPresented: $confirm,
            confirm: chosen.isEmpty ? t("Сохранить проверку", "Save scan") : t("Разрешить перенос", "Allow moves"),
            glyph: .ledger, danger: false, language: vm.language,
            message: t("Интервал в днях", "Days") + " · \(days)\n" + (chosen.isEmpty ? t("Только проверка", "Scan only") :
                t("Автоматически переносить в Корзину только эти папки", "Automatically trash only these folders") + "\n" + chosen.sorted().joined(separator: "\n"))) {
            CacheSchedule.current = CacheSchedule(days: days, paths: chosen)
            needsReview = false
        }
        // macOS shows the menu item in the system language, not in the one chosen in Settings.
        let service = Bundle.main.localizedString(forKey: "Проверить в CliCla", value: nil, table: "ServicesMenu")
        NeoPanel(title: t("FINDER И ОСТАТКИ ПРОГРАММ", "FINDER & APP LEFTOVERS"), padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text(t("В Finder выберите файл, папку или приложение → Службы → \(service). Можно перетащить объект в окно.", "In Finder select a file, folder or app → Services → \(service), or drop it into this window."))
                NeoCheckRow(title: t("Замечать удалённые программы и искать их остатки (раз в 15 минут)", "Notice removed apps and look for their leftovers (every 15 minutes)"), isOn: $watch)
                    .onChange(of: watch) { _, value in
                        if value { Task { await vm.tickSchedule(inventoryOnly: true) } }
                        else {
                            UserDefaults.standard.removeObject(forKey: "seenApplications")
                            vm.leftoverPaths = []
                        }
                    }
                if watch {
                    Text(t("Возможные остатки · только просмотр", "Possible leftovers · read only") + " · \(vm.leftoverPaths.count)")
                    ForEach(vm.leftoverPaths, id: \.self) { path in
                        NeoButton(title: path, compact: true) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                    }
                }
            }
        }
    }
}
