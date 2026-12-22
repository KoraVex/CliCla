import SwiftUI
import CliClaCore

struct DashboardView: View {
    @Bindable var vm: CleanerViewModel
    @State private var capacity: URLResourceValues?
    @State private var confirmThinning = false

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 18) {
                        // A fixed ideal width keeps the two columns when the status text grows.
                        scanPanel.frame(minWidth: 450, idealWidth: 450)
                        storagePanel.frame(width: 342)
                    }
                    VStack(spacing: 14) { scanPanel; storagePanel }
                }
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    NeoButton(title: t("Проверить только кэши", "Scan caches only"), icon: .search,
                              disabled: vm.isScanning || vm.isCleaning || vm.isAnalyzingAI) {
                        Task { await vm.runScan(cachesOnly: true) }
                    }
                    NeoButton(title: t("Объяснить с ИИ", "Explain with AI"), icon: .spark, disabled: vm.isCleaning) {
                        vm.chooseFileToExplain()
                    }
                    Text(t("Проверка кэшей занимает секунды и отмечает только безопасное. Ничего не удаляется без вашего подтверждения.",
                           "The cache scan takes seconds and marks only safe items. Nothing is removed without your confirmation."))
                        .font(NeoTheme.body(13)).fixedSize(horizontal: false, vertical: true)
                }
                if let report = vm.report {
                    if !report.fullDiskAccessGranted { fdaWarningBanner }
                    if let count = report.inaccessibleCount, count > 0 {
                        Text(t("Часть папок прочитать не удалось: \(count)",
                               "Some folders could not be read: \(count)"))
                            .foregroundStyle(NeoTheme.crimson)
                        if !vm.scanDiagnostics.isEmpty {
                            DisclosureGroup(t("Показать примеры (до 50)", "Show examples (up to 50)")) {
                                Text(vm.scanDiagnostics.joined(separator: "\n")).font(NeoTheme.micro(11))
                                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    HStack(spacing: 16) {
                        riskTile(.safe, .safe, NeoTheme.mint)
                        riskTile(.review, .review, NeoTheme.peach)
                        riskTile(.personal, .personal, NeoTheme.lilac)
                    }
                    if !vm.cacheReport && FileManager.default.fileExists(atPath: DiskScanner.deviceFS) {
                        Text(t("Файлы подключённых iPhone и iPad не учитываются.",
                               "Files on connected iPhones and iPads are not counted."))
                            .font(NeoTheme.body(12)).foregroundStyle(NeoTheme.inkMuted)
                    }
                    if !report.grayZoneNodes.isEmpty { grayZonePanel(report) }
                } else {
                    Text(t("Быстрый доступ", "Quick access")).font(NeoTheme.display(21))
                    HStack(spacing: 16) {
                        tile(.largeFiles, NeoTheme.mint, t("Найти самые тяжёлые файлы", "Find what takes up space"))
                        tile(.duplicates, NeoTheme.lilac, t("Сравнить точные копии", "Compare identical copies"))
                        tile(.uninstaller, NeoTheme.peach, t("Удалить программу и её данные", "Remove an app and its data"))
                    }
                }
                utilities
                if !vm.lastCleanupResults.isEmpty { cleanupResultsPanel }
            }
            .padding(24)
            .frame(maxWidth: 1320)
            .frame(maxWidth: .infinity)
        }
        .task {
            capacity = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        }
        .neoConfirm(t("Удалить часть локальных снимков?", "Remove some local snapshots?"), isPresented: $confirmThinning,
            confirm: t("Удалить старые снимки", "Remove old snapshots"), glyph: .ledger, language: vm.language,
            message: t("macOS удалит часть локальных точек восстановления Time Machine. Внешние копии сохранятся.",
                       "macOS will remove local Time Machine restore points. External backups will be kept.")) {
            Task { await vm.thinTimeMachineSnapshots() }
        }
        .neoConfirm(t("Удалить содержимое Корзины навсегда?", "Permanently delete the Trash?"), isPresented: Binding(
            get: { vm.pendingTrash != nil }, set: { if !$0 { vm.pendingTrash = nil } }),
            confirm: t("Удалить навсегда", "Delete Permanently"), language: vm.language,
            message: vm.pendingTrash.map(trashQuestion) ?? "") {
            if let items = vm.pendingTrash { Task { await vm.emptyTrash(items) } }
        }
    }

    private func trashQuestion(_ items: [TrashItem]) -> String {
        let size = ByteFormat.string(items.reduce(0) { $0 + $1.bytes }, approximate: true)
        let names = items.sorted { $0.bytes > $1.bytes }.prefix(5)
            .map { "• " + ($0.path as NSString).lastPathComponent + " · " + ByteFormat.string($0.bytes) }.joined(separator: "\n")
        return t("Объектов: \(items.count), \(size). Вернуть их будет нельзя. Корзины внешних дисков останутся. Объекты с репозиториями Git CliCla не удаляет.\n\nСамые крупные:\n",
                 "Items: \(items.count), \(size). This cannot be undone. Trash on external disks stays. CliCla does not delete items with Git repositories.\n\nLargest:\n") + names
    }

    private var scanPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(vm.report == nil ? t("ПРОВЕРКА ДИСКА", "DISK SCAN") : t("МОЖНО БЕЗОПАСНО УДАЛИТЬ", "SAFE TO REMOVE"))
                        .font(NeoTheme.micro(12)).tracking(1.2)
                    Text(vm.isScanning ? t("Идёт проверка", "Scanning…") :
                            vm.report == nil ? t("Что на диске?", "What's on disk?") :
                            ByteFormat.string(vm.liveSafeReclaimableBytes, approximate: true))
                        .font(NeoTheme.display(35)).lineLimit(1).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
                    Text(vm.report == nil && !vm.isScanning
                         ? t("Узнайте, что занимает место. Проверка не удаляет файлы.", "See what takes up space. Scanning keeps all your files intact.")
                         : vm.statusMessage)
                        .font(NeoTheme.body(14)).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(vm.statusMessage)
                    let review = vm.findings(for: .review).filter { !$0.isBlockedBySafety }.estimatedFootprint
                    if vm.report != nil, !vm.isScanning, review > 0 {
                        Text(t("Ещё \(ByteFormat.string(review, approximate: true)) требует вашей проверки.",
                               "Another \(ByteFormat.string(review, approximate: true)) needs your review."))
                            .font(NeoTheme.body(14)).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                DriveArtwork()
            }
            // Below the picture: beside it the labels do not fit.
            HStack(spacing: 12) {
                if vm.isScanning {
                    NeoSpinner()
                    NeoButton(title: t("Отменить", "Cancel"), icon: .close) { vm.cancelActiveScan() }
                } else {
                    NeoButton(title: t("Проверить весь диск", "Scan whole disk"),
                                icon: vm.report == nil ? .search : .refresh, variant: .primary, disabled: vm.isCleaning) {
                        Task { await vm.runScan() }
                    }
                    if vm.liveSafeReclaimableBytes > 0 {
                        NeoButton(title: t("Очистить безопасное", "Clean safe items"),
                                    icon: .shieldCheck, variant: .safe, disabled: vm.isCleaning) {
                            vm.triggerQuickSafeClean()
                        }
                    } else {
                        Text("⌘R").font(NeoTheme.label(13))
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 224, maxHeight: .infinity, alignment: .leading)
        .outlined(NeoTheme.violet)
    }

    private var storagePanel: some View {
        let total = vm.report?.metrics.totalBytes ?? Int64(capacity?.volumeTotalCapacity ?? 0)
        let free = vm.report?.metrics.availableBytes ?? Int64(capacity?.volumeAvailableCapacity ?? 0)
        let used = min(1, max(0, 1 - Double(free) / Double(max(1, total))))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(t("Хранилище", "Storage"), systemImage: "internaldrive")
                Spacer()
                Text(total > 0 ? ByteFormat.string(total) : "—").monospacedDigit()
            }.font(NeoTheme.heading())
            Spacer(minLength: 0)
            Text(total > 0 ? ByteFormat.string(free) : "—").font(NeoTheme.display(35))
                + Text(t(" свободно", " free")).font(NeoTheme.body(14))
            GeometryReader { proxy in
                Rectangle().fill(NeoTheme.surfaceInset)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(NeoTheme.yellow).frame(width: proxy.size.width * used)
                    }
                    .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2))
            }.frame(height: 20)
            HStack {
                Text(t("Занято", "Used"))
                Spacer()
                Text(total > 0 ? "\(ByteFormat.string(total - free)) · \(Int((used * 100).rounded()))%" : "—")
            }.font(NeoTheme.body())
            if let metrics = vm.report?.metrics {
                HStack {
                    Text(t("macOS освободит сама", "Freed by macOS if needed"))
                    Spacer()
                    Text(ByteFormat.string(metrics.purgeableBytes))
                }.font(NeoTheme.body())
                if let models = metrics.appleModelsBytes {
                    HStack {
                        Text(t("Модели Apple Intelligence", "Apple Intelligence models"))
                        Spacer()
                        Text(ByteFormat.string(models))
                    }.font(NeoTheme.body())
                        .help(t("Эти файлы скачала macOS. CliCla их только показывает и не удаляет.",
                                "macOS downloaded these files. CliCla only shows them and never removes them."))
                }
            } else {
                Button { vm.selectedSection = .spaceLens } label: {
                    Label(t("Карта папок", "Folder map"), systemImage: "arrow.up.right")
                }.buttonStyle(.plain).foregroundStyle(NeoTheme.cobalt).font(NeoTheme.heading(13))
            }
        }
        .padding(20).frame(maxHeight: .infinity).outlined(NeoTheme.surface)
    }

    private func riskTile(_ risk: RiskLevel, _ section: AppSection, _ color: Color) -> some View {
        let items = vm.findings(for: risk)
        let size = items.estimatedFootprint
        return tile(section, color, "\(t("Объектов", "Items")): \(items.count) · \(ByteFormat.string(size, approximate: true))")
    }

    private func tile(_ section: AppSection, _ color: Color, _ detail: String) -> some View {
        Button { vm.selectedSection = section } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: section.icon).font(.system(size: 23, weight: .bold))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 17, weight: .bold))
                }.frame(height: 30)
                Text(L10n.sectionTitle(section, lang: vm.language)).font(NeoTheme.heading(18))
                Text(detail).font(NeoTheme.body()).lineLimit(1).minimumScaleFactor(0.8)
            }.foregroundStyle(.black).padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(TileStyle(fill: color))
    }

    private var utilities: some View {
        HStack(spacing: 12) {
            if !vm.cacheReport, let metrics = vm.report?.metrics {
                Label(t("Локальные снимки Time Machine: \(metrics.localSnapshots.count)", "Local Time Machine snapshots: \(metrics.localSnapshots.count)"), systemImage: "clock.arrow.circlepath")
                if !metrics.localSnapshots.isEmpty {
                    NeoButton(title: t("Удалить старые снимки", "Remove old snapshots"),
                                compact: true, disabled: vm.isCleaning || vm.isScanning) {
                        confirmThinning = true
                    }
                }
            } else {
                Label(t("Проверка идёт на вашем Mac, данные никуда не отправляются", "The scan runs on your Mac. Nothing is sent anywhere"), systemImage: "lock.shield")
            }
            Spacer()
            NeoButton(title: t("Корзина", "Trash") + " · " + (vm.trashSizeBytes == 0 ? t("0 Б", "0 B") : ByteFormat.string(vm.trashSizeBytes)),
                        icon: .trash, compact: true) { vm.revealTrash() }
                .help(t("Открыть Корзину в Finder", "Open the Trash in Finder"))
            if vm.trashSizeBytes > 0 {
                NeoButton(title: t("Очистить…", "Empty…"), compact: true, disabled: vm.isCleaning || vm.isScanning) {
                    Task { await vm.requestEmptyTrash() }
                }
                .accessibilityLabel(t("Очистить Корзину", "Empty Trash"))
            }
        }.font(NeoTheme.body()).foregroundStyle(NeoTheme.inkMuted)
    }

    private var fdaWarningBanner: some View {
        NeoPanel(padding: 12) {
            HStack(spacing: 12) {
                NeoIcon(glyph: .warning, size: 22, color: NeoTheme.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Нет полного доступа к диску", "Full Disk Access not granted"))
                        .font(NeoTheme.label(12))
                        .foregroundStyle(NeoTheme.ink)
                    Text(t(
                        "Без него macOS скрывает часть системных кэшей, Safari, Mail и Корзину.",
                        "Without FDA, macOS hides system caches, Safari, Mail, and Trash."
                    ))
                    .font(NeoTheme.body(11.5, weight: .regular))
                    .foregroundStyle(NeoTheme.inkMuted)
                }
                Spacer()
                NeoButton(title: t("Открыть настройки", "Open settings"), variant: .secondary, compact: true) {
                    vm.openFullDiskAccessSettings()
                }
            }
        }
    }

    private func grayZonePanel(_ report: ScanReport) -> some View {
        NeoPanel(
            title: t("Нераспознанные папки", "Unclassified folders"),
            badge: "\(report.grayZoneNodes.count)",
            accent: NeoTheme.cobalt,
            padding: 12
        ) {
            HStack(spacing: 12) {
                NeoIcon(glyph: .folderQuestion, size: 20, color: NeoTheme.cobalt)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t(
                        "Не удалось определить · \(ByteFormat.string(report.grayZoneNodes.reduce(0) { $0 + $1.allocatedBytes }))",
                        "Could not identify · \(ByteFormat.string(report.grayZoneNodes.reduce(0) { $0 + $1.allocatedBytes }))"
                    ))
                    .font(NeoTheme.heading(12.5))
                    .foregroundStyle(NeoTheme.ink)
                    Text(t(
                        "Откройте список и решите сами или попросите ИИ подсказать.",
                        "Open the list and decide yourself, or ask AI for a hint."
                    ))
                    .font(NeoTheme.body(11.5, weight: .regular))
                    .foregroundStyle(NeoTheme.inkMuted)
                }
                Spacer()
                NeoButton(title: t("Что увидит ИИ", "What AI sees"), icon: .eye, variant: .secondary, compact: true) {
                    vm.showPayloadInspector = true
                }
                NeoButton(title: t("Открыть", "Open"), variant: .primary, compact: true) {
                    vm.selectedSection = .grayZone
                }
            }
        }
    }

    private var cleanupResultsPanel: some View {
        NeoPanel(
            title: t("РЕЗУЛЬТАТЫ ПОСЛЕДНЕГО ЗАПУСКА", "LAST RUN RESULTS"),
            badge: "\(vm.lastCleanupResults.count)",
            padding: 12
        ) {
            VStack(spacing: 6) {
                ForEach(vm.lastCleanupResults) { r in
                    NeoRowCard(accentBar: r.succeeded ? NeoTheme.phosphor : NeoTheme.crimson) {
                        HStack(alignment: .top, spacing: 10) {
                            NeoIcon(
                                glyph: r.succeeded ? .check : .close,
                                size: 13,
                                color: r.succeeded ? NeoTheme.phosphor : NeoTheme.crimson
                            )
                            .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.core(r.message, lang: vm.language))
                                    .font(NeoTheme.body(12))
                                    .foregroundStyle(NeoTheme.ink)
                                if let delta = r.observedDelta, delta.magnitude >= 1_000_000 {
                                    Text(t("Изменение свободного места ", "Free space change ") + ByteFormat.delta(delta))
                                        .font(NeoTheme.micro(11))
                                }
                                Text(r.path)
                                    .font(NeoTheme.micro(10.5))
                                    .foregroundStyle(NeoTheme.inkMuted)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if r.receipt != nil {
                                NeoButton(title: t("Восстановить", "Restore"), compact: true) {
                                    Task { await vm.restore(r) }
                                }
                                .disabled(vm.isCleaning || vm.isScanning)
                                .accessibilityLabel(t("Восстановить ", "Restore ") + (r.path as NSString).lastPathComponent)
                            }
                            Text(ByteFormat.string(r.estimatedBytes))
                                .font(NeoTheme.label(12).monospacedDigit())
                                .foregroundStyle(NeoTheme.ink)
                        }
                    }
                }
            }
        }
    }
}

private struct TileStyle: ButtonStyle {
    let fill: Color
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shift: CGFloat = configuration.isPressed ? 4 : (hovering ? -2 : 0)
        configuration.label.outlined(fill, depth: 4 - shift)
            .offset(x: shift, y: shift).onHover { hovering = $0 }
    }
}

private struct DriveArtwork: View {
    var body: some View {
        ZStack {
            VStack(spacing: 10) {
                ZStack {
                    Circle().fill(NeoTheme.lilac).overlay(Circle().strokeBorder(.black, lineWidth: 3))
                    Circle().strokeBorder(.black, lineWidth: 2).padding(10)
                    Circle().fill(NeoTheme.yellow).overlay(Circle().strokeBorder(.black, lineWidth: 3)).padding(24)
                    Capsule().fill(.black).frame(width: 9, height: 41).rotationEffect(.degrees(-28)).offset(x: 22, y: 17)
                }.frame(width: 76, height: 76)
                HStack {
                    Rectangle().frame(width: 42, height: 6)
                    Spacer()
                    Circle().fill(NeoTheme.mint).overlay(Circle().strokeBorder(.black, lineWidth: 2)).frame(width: 12)
                }.foregroundStyle(.black)
            }.padding(12).frame(width: 104, height: 128).outlined(.white, depth: 6)
                .rotationEffect(.degrees(12))
            Image(systemName: "sparkle").font(.system(size: 40)).foregroundStyle(NeoTheme.yellow).offset(x: -56, y: -60)
            Image(systemName: "sparkle").font(.system(size: 22)).offset(x: 62, y: 46)
        }.frame(width: 152, height: 162).accessibilityHidden(true)
    }
}
