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
                    NeoButton(title: t("Проверить кэши", "Scan caches"), icon: .search,
                              disabled: vm.isScanning || vm.isCleaning || vm.isAnalyzingAI) {
                        Task { await vm.runScan(cachesOnly: true) }
                    }
                    NeoButton(title: t("Объяснить с ИИ", "Explain with AI"), icon: .spark, disabled: vm.isCleaning) {
                        vm.chooseFileToExplain()
                    }
                    Text(t("Быстрый режим выбирает группу A. Полный аудит сохраняет ваш выбор правил. Удаление после подтверждения.",
                           "Quick scan selects group A. Full scan respects your saved selection rules. Removal requires confirmation."))
                        .font(NeoTheme.body(13)).fixedSize(horizontal: false, vertical: true)
                }
                if let report = vm.report {
                    if !report.fullDiskAccessGranted { fdaWarningBanner }
                    if let count = report.inaccessibleCount, count > 0 {
                        Text(t("Неполный обход. Ошибок доступа или чтения: \(count)",
                               "Partial scan. Access or read errors: \(count)"))
                            .foregroundStyle(NeoTheme.crimson)
                        if !vm.scanDiagnostics.isEmpty {
                            DisclosureGroup(t("Диагностика на этом Mac · до 50 примеров", "Local diagnostics · up to 50 samples")) {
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
                        Text(t("Данные подключённых устройств (DeviceFS) исключены из объёма этого Mac.",
                               "Connected device storage (DeviceFS) is excluded from this Mac’s totals."))
                            .font(NeoTheme.body(12)).foregroundStyle(NeoTheme.inkMuted)
                    }
                    if !report.grayZoneNodes.isEmpty { grayZonePanel(report) }
                } else {
                    Text(t("Быстрый доступ", "Quick access")).font(NeoTheme.display(21))
                    HStack(spacing: 16) {
                        tile(.largeFiles, NeoTheme.mint, t("Найти самые тяжёлые файлы", "Find what takes up space"))
                        tile(.duplicates, NeoTheme.lilac, t("Сравнить точные копии", "Compare identical copies"))
                        tile(.uninstaller, NeoTheme.peach, t("Удалить приложение и его данные", "Remove an app and its data"))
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
        .neoConfirm(t("Проредить локальные снимки?", "Thin local snapshots?"), isPresented: $confirmThinning,
            confirm: t("Проредить", "Thin snapshots"), glyph: .ledger, language: vm.language,
            message: t("macOS удалит часть локальных точек восстановления Time Machine. Внешние копии сохранятся.",
                       "macOS will remove local Time Machine restore points. External backups will be kept.")) {
            Task { await vm.thinTimeMachineSnapshots() }
        }
    }

    private var scanPanel: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 12) {
                Text(vm.report == nil ? t("АУДИТ ДИСКА", "DISK AUDIT") : vm.cacheReport ? t("КЭШИ · A + B", "CACHES · A + B") : t("ОБЪЁМ ОБЪЕКТОВ · A + B", "ITEM SIZE · A + B"))
                    .font(NeoTheme.micro(12)).tracking(1.2)
                Text(vm.isScanning ? t("Идёт проверка", "Scanning…") :
                        vm.report == nil ? t("Что на диске?", "What's on disk?") :
                        ByteFormat.string(vm.liveTotalReclaimableBytes, approximate: true))
                    .font(NeoTheme.display(35)).lineLimit(1).minimumScaleFactor(0.7)
                Text(vm.report == nil && !vm.isScanning
                     ? t("Узнайте, что занимает место. Проверка не удаляет файлы.", "See what takes up space. Scanning keeps all your files intact.")
                     : vm.statusMessage)
                    .font(NeoTheme.body(14)).lineLimit(3).help(vm.statusMessage)
                Spacer(minLength: 4)
                HStack(spacing: 12) {
                    if vm.isScanning {
                        NeoSpinner()
                        NeoButton(title: t("Отменить", "Cancel"), icon: .close) { vm.cancelActiveScan() }
                    } else {
                        NeoButton(title: vm.report == nil || vm.cacheReport ? t("Сканировать диск", "Scan disk") : t("Повторить", "Rescan"),
                                    icon: vm.report == nil ? .search : .refresh, variant: .primary, disabled: vm.isCleaning) {
                            Task { await vm.runScan() }
                        }
                        if vm.liveSafeReclaimableBytes > 0 {
                            NeoButton(title: t("Очистить A", "Clean A"),
                                        icon: .shieldCheck, variant: .safe, disabled: vm.isCleaning) {
                                vm.triggerQuickSafeClean()
                            }
                        } else {
                            Text("⌘R").font(NeoTheme.label(13))
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            DriveArtwork()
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
                    .overlay(Rectangle().strokeBorder(.black, lineWidth: 2))
            }.frame(height: 20)
            HStack {
                Text(t("Занято", "Used"))
                Spacer()
                Text(total > 0 ? "\(ByteFormat.string(total - free)) · \(Int((used * 100).rounded()))%" : "—")
            }.font(NeoTheme.body())
            if let metrics = vm.report?.metrics {
                HStack {
                    Text(t("Очищаемое macOS", "Purgeable by macOS"))
                    Spacer()
                    Text(ByteFormat.string(metrics.purgeableBytes))
                }.font(NeoTheme.body())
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
                Label("Time Machine · \(metrics.localSnapshots.count)", systemImage: "clock.arrow.circlepath")
                if !metrics.localSnapshots.isEmpty {
                    NeoButton(title: t("Проредить", "Thin snapshots"),
                                compact: true, disabled: vm.isCleaning || vm.isScanning) {
                        confirmThinning = true
                    }
                }
            } else {
                Label(t("Локальная проверка без отправки данных в AI", "Local scan without sending data to AI"), systemImage: "lock.shield")
            }
            Spacer()
            NeoButton(title: t("Корзина", "Trash") + " · " + (vm.trashSizeBytes == 0 ? t("0 Б", "0 B") : ByteFormat.string(vm.trashSizeBytes)),
                        icon: .trash, compact: true) { vm.revealTrash() }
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
                        "Серая зона · \(ByteFormat.string(report.grayZoneNodes.reduce(0) { $0 + $1.allocatedBytes }))",
                        "Gray zone · \(ByteFormat.string(report.grayZoneNodes.reduce(0) { $0 + $1.allocatedBytes }))"
                    ))
                    .font(NeoTheme.heading(12.5))
                    .foregroundStyle(NeoTheme.ink)
                    Text(t(
                        "Посмотрите, что уйдёт в ИИ, или запустите разбор.",
                        "See exactly what AI would receive, or run the optional triage."
                    ))
                    .font(NeoTheme.body(11.5, weight: .regular))
                    .foregroundStyle(NeoTheme.inkMuted)
                }
                Spacer()
                NeoButton(title: t("Данные для ИИ", "Data for AI"), icon: .eye, variant: .secondary, compact: true) {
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
                                if let delta = r.observedDelta {
                                    Text(t("Изменение свободного места ", "Free space change ") + ByteFormat.delta(delta))
                                        .font(NeoTheme.micro(11))
                                }
                                Text(r.path)
                                    .font(NeoTheme.micro(10.5))
                                    .foregroundStyle(NeoTheme.inkMuted)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if let receipt = r.receipt {
                                NeoButton(title: t("Восстановить", "Restore"), compact: true) {
                                    do {
                                        try receipt.restore()
                                        vm.lastCleanupResults.removeAll { $0.id == r.id }
                                        vm.statusMessage = t("Восстановлено. Обновите результаты.", "Restored. Rescan to update results.")
                                        Task { await vm.refreshTrashSize() }
                                    } catch {
                                        vm.errorBanner = error.localizedDescription
                                    }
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
