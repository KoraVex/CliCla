import SwiftUI
import CliClaCore

@main
struct CliClaMacApp: App {
    @NSApplicationDelegateAdaptor(CliClaDelegate.self) private var delegate
    init() { CloudPolicy.keepFilesInCloud() }
    @Environment(\.openWindow) private var openWindow
    private var vm: CleanerViewModel { delegate.vm }

    var body: some Scene {
        Window("CliCla", id: "main") {
            MainContentView(vm: vm)
                .frame(minWidth: 960, minHeight: 620)
                .tint(NeoTheme.cobalt)
                .environment(\.locale, vm.language.locale)
                .dropDestination(for: URL.self) { urls, _ in delegate.inspect(urls) }
                .task {
                    delegate.reopen = { openWindow(id: "main") }
                    vm.startSchedule()
                    await vm.startMonitorIfEnabled()
                    await vm.refreshTrashSize()
                    vm.checkScheduledReminderIfDue()
                }
        }
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(after: .newItem) {
                Button(L10n.t("Сканировать диск", "Scan Disk", lang: vm.language)) {
                    Task { await vm.runScan() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(vm.isScanning || vm.isCleaning)
            }
            CommandGroup(replacing: .appSettings) {
                Button(L10n.t("Настройки…", "Settings…", lang: vm.language)) {
                    vm.selectedSection = .settings
                }.keyboardShortcut(",", modifiers: .command)
            }
        }

        MenuBarExtra("CliCla", systemImage: "internaldrive") {
            VStack(alignment: .leading, spacing: 6) {
                Button(L10n.t("Открыть CliCla", "Open CliCla", lang: vm.language)) {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                if let report = vm.report {
                    Text("\(L10n.t("Свободно", "Free", lang: vm.language)): \(ByteFormat.string(report.metrics.availableBytes))")
                        .font(.headline.monospacedDigit())
                    Text("\(L10n.t("Можно безопасно удалить", "Safe to clean", lang: vm.language)): \(ByteFormat.string(vm.liveSafeReclaimableBytes, approximate: true))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text(L10n.t("CLICLA — место на диске", "CLICLA — Disk Space", lang: vm.language))
                        .font(.headline)
                }
                Divider()
                Button(L10n.t("Сканировать диск", "Scan Disk", lang: vm.language)) {
                    Task { await vm.runScan() }
                }
                .disabled(vm.isScanning || vm.isCleaning)
                if vm.report != nil && vm.liveSafeReclaimableBytes > 0 {
                    Button(
                        L10n.t("Очистить безопасное (\(ByteFormat.string(vm.liveSafeReclaimableBytes, approximate: true)))", "Clean Safe Items (\(ByteFormat.string(vm.liveSafeReclaimableBytes, approximate: true)))", lang: vm.language)
                    ) {
                        NSApplication.shared.activate(ignoringOtherApps: true)
                        openWindow(id: "main")
                        vm.triggerQuickSafeClean()
                    }
                }
                Button(L10n.t("Проверить обновления...", "Check for Updates...", lang: vm.language)) {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    vm.showUpdateSheet = true
                }
                Divider()
                Button(L10n.t("Выйти из CliCla", "Quit CliCla", lang: vm.language)) {
                    NSApplication.shared.terminate(nil)
                }
            }
            .padding(8)
        }
    }
}

struct MainContentView: View {
    @Bindable var vm: CleanerViewModel

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    @State private var lastVisited: [WorkspaceGroup: AppSection] = [:]

    var body: some View {
        VStack(spacing: 0) {
            navigation
            detailContent
                .id("\(vm.selectedSection)-\(vm.textSize)")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            notices
            if vm.selectedSection.usesFindingsBar && vm.report != nil {
                Rectangle().fill(NeoTheme.border).frame(height: 2)
                findingsActionBar
            }
        }
        .foregroundStyle(NeoTheme.ink)
        .background(NeoTheme.desktopBg)
        .sheet(item: $vm.fileQuestion) { question in
            FileInsightView(question: question, vm: vm)
        }
        .sheet(isPresented: $vm.showPayloadInspector) {
            PayloadInspectorSheet(payload: vm.currentPayload, language: vm.language)
        }
        .sheet(isPresented: $vm.showUpdateSheet) {
            UpdateSheetView(vm: vm)
        }
        .sheet(item: $vm.pendingCleanup) { request in
            CleanupConfirmationSheet(request: request, language: vm.language) {
                vm.pendingCleanup = nil
            } confirm: {
                vm.pendingCleanup = nil
                Task { await vm.executeSelectedCleanup(confirmed: request) }
            }
        }
        // Text without its own font follows the text size setting too, sheets included.
        .font(NeoTheme.body())
    }

    /// Notices come and go, so they sit below the page: at the top they moved every button under the pointer.
    @ViewBuilder private var notices: some View {
        if let error = vm.errorBanner {
            notice {
                NeoIcon(glyph: .warning, size: 16, color: NeoTheme.crimson)
                Text(error).font(NeoTheme.body(12)).foregroundStyle(NeoTheme.crimson).lineLimit(3).textSelection(.enabled)
                Spacer()
                NeoButton(title: t("Закрыть", "Dismiss"), icon: .close, compact: true) { vm.errorBanner = nil }
            }
        }
        if vm.isScanning && vm.selectedSection != .overview {
            notice {
                NeoSpinner()
                Text(vm.statusMessage).font(NeoTheme.body(12)).lineLimit(1)
                Spacer()
                NeoButton(title: t("Отменить", "Cancel"), icon: .close, compact: true) { vm.cancelActiveScan() }
            }
        }
    }

    private func notice<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(NeoTheme.border).frame(height: 2)
            HStack(spacing: 10) { content() }.padding(.horizontal, 16).padding(.vertical, 8)
        }
        .background(NeoTheme.surface)
    }

    private var group: WorkspaceGroup? {
        WorkspaceGroup.allCases.first { $0.sections.contains(vm.selectedSection) }
    }

    private var navigation: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "internaldrive.fill")
                        .font(.system(size: 17, weight: .black))
                        .foregroundStyle(.black)
                        .frame(width: 34, height: 32)
                        .outlined(NeoTheme.yellow, depth: 2)
                        .rotationEffect(.degrees(-6))
                    Text("CliCla").font(NeoTheme.display(23)).tracking(-1)
                }
                .help("CliCla v\(CliClaVersion.runningVersion())")
                Spacer(minLength: 10)
                ForEach(WorkspaceGroup.allCases) { item in
                    let title = L10n.groupTitle(item, lang: vm.language)
                    Button {
                        if group != item { vm.selectedSection = lastVisited[item] ?? item.start }
                    } label: {
                        Text(title).font(NeoTheme.heading(14))
                            .padding(.horizontal, 14).frame(height: 34)
                    }
                    .buttonStyle(TabStyle(selected: item == group))
                }
                Spacer(minLength: 10)
                utility(.auditLog)
                utility(.settings)
                Button { vm.showUpdateSheet = true } label: {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 17, weight: .bold)).frame(width: 34, height: 32)
                }
                .buttonStyle(TabStyle(selected: vm.localRepoCheck?.updateAvailable == true))
                .help(t("Обновления", "Updates") + " · v" + CliClaVersion.runningVersion())
                .accessibilityLabel(t("Обновления", "Updates"))
            }
            .padding(.horizontal, 22).padding(.vertical, 12)
            Rectangle().fill(NeoTheme.border).frame(height: 2)
            if let group, group.sections.count > 1 {
                HStack(spacing: 5) {
                    ForEach(group.sections) { section in
                        Button { vm.selectedSection = section } label: {
                            HStack(spacing: 5) {
                                Text(L10n.sectionTitle(section, lang: vm.language))
                                if let count = badgeCount(for: section), count > 0 {
                                    Text(String(count)).monospacedDigit()
                                }
                            }
                            .font(NeoTheme.label(12))
                            .padding(.horizontal, 9).frame(height: 28)
                        }
                        .buttonStyle(TabStyle(selected: vm.selectedSection == section, secondary: true))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.vertical, 7)
                .background(NeoTheme.surfaceInset)
                Rectangle().frame(height: 1).foregroundStyle(NeoTheme.borderSubtle)
            }
        }
        .background(NeoTheme.surface)
        .onChange(of: vm.selectedSection) { _, section in
            if let group { lastVisited[group] = section }
        }
    }

    private func utility(_ section: AppSection) -> some View {
        let title = L10n.sectionTitle(section, lang: vm.language)
        return Button { vm.selectedSection = section } label: {
            Image(systemName: section.icon).font(.system(size: 16, weight: .bold))
                .frame(width: 34, height: 32)
        }
        .buttonStyle(TabStyle(selected: vm.selectedSection == section))
        .help(title).accessibilityLabel(title)
    }

    @ViewBuilder private var detailContent: some View {
        switch vm.selectedSection {
        case .overview:
            DashboardView(vm: vm)
        case .safe:
            FindingsListView(vm: vm, risk: .safe)
        case .review:
            FindingsListView(vm: vm, risk: .review)
        case .personal:
            FindingsListView(vm: vm, risk: .personal)
        case .grayZone:
            GrayZoneView(vm: vm)
        case .spaceLens:
            SpaceLensView(vm: vm)
        case .largeFiles:
            LargeFilesView(vm: vm)
        case .duplicates:
            DuplicatesView(vm: vm)
        case .projectArtifacts:
            ProjectArtifactsView(vm: vm)
        case .aiModels:
            AIModelsView(vm: vm)
        case .vmImages:
            VMImagesView(vm: vm)
        case .uninstaller:
            UninstallerView(vm: vm)
        case .launchAgents:
            LaunchAgentsView(vm: vm)
        case .monitor:
            MonitorView(vm: vm)
        case .auditLog:
            AuditLogView(vm: vm)
        case .settings:
            SettingsView(vm: vm)
        }
    }

    private var findingsActionBar: some View {
        HStack(spacing: 12) {
            if vm.selectedFindings.isEmpty {
                Text(emptySelectionHint)
                    .foregroundStyle(NeoTheme.inkMuted)
            } else {
                Text(t("Выбрано: \(vm.selectedFindings.count)", "Selected: \(vm.selectedFindings.count)"))
                    .font(NeoTheme.heading(13).monospacedDigit())
            }
            Spacer()
            NeoButton(
                title: vm.copiedScriptToast ? t("Скопировано", "Copied") :
                    t("Скопировать список", "Copy list"),
                icon: vm.copiedScriptToast ? .check : .terminal,
                compact: true,
                disabled: vm.selectedFindings.isEmpty && vm.findings(for: .safe).isEmpty
            ) {
                vm.copyShellScriptToClipboard()
            }

            NeoButton(
                title: vm.selectedFindings.isEmpty ? t("Очистить", "Clean up") :
                    "\(t("Очистить", "Clean up")) (\(vm.selectedFindings.count) · \(ByteFormat.string(vm.selectedBytes, approximate: true)))",
                icon: .trash,
                variant: .danger,
                compact: false,
                disabled: vm.selectedFindings.isEmpty || vm.isCleaning || vm.isScanning || vm.isAnalyzingAI
            ) {
                vm.requestCleanupConfirmation()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(NeoTheme.surface)
    }

    private var emptySelectionHint: String {
        switch vm.selectedSection {
        case .overview: return t("Откройте раздел и отметьте, что очистить", "Open a section and tick what to clean")
        case .personal: return t("Эти папки защищены, удалить их здесь нельзя", "These folders are protected and cannot be removed here")
        case .grayZone: return t("Сначала узнайте, что это за папки", "Find out what these folders are first")
        default: return t("Отметьте то, что хотите очистить", "Tick what you want to clean")
        }
    }

    private func badgeCount(for section: AppSection) -> Int? {
        switch section {
        case .safe: return vm.findings(for: .safe).count
        case .review: return vm.findings(for: .review).count
        case .personal: return vm.findings(for: .personal).count
        case .grayZone: return vm.report?.grayZoneNodes.count
        case .spaceLens: return nil
        case .largeFiles: return vm.largeFiles.isEmpty ? nil : vm.largeFiles.count
        case .duplicates: return vm.duplicateGroups.filter { !$0.extraCopies.isEmpty }.count
        case .projectArtifacts: return vm.projectArtifacts.isEmpty ? nil : vm.projectArtifacts.count
        case .aiModels: return vm.localAIModels.isEmpty ? nil : vm.localAIModels.count
        case .vmImages: return vm.vmImages.isEmpty ? nil : vm.vmImages.count
        case .uninstaller: return vm.installedApps.isEmpty ? nil : vm.installedApps.count
        case .launchAgents:
            let broken = vm.launchAgents.filter { !$0.programExists }.count
            return broken > 0 ? broken : nil
        case .monitor: return vm.monitorAlerts.isEmpty ? nil : vm.monitorAlerts.count
        default: return nil
        }
    }
}

private struct TabStyle: ButtonStyle {
    let selected: Bool
    var secondary = false
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(selected ? (secondary ? Color.white : .black) : NeoTheme.ink)
            .contentShape(Rectangle())
            .background {
                if selected {
                    Rectangle().fill(secondary ? NeoTheme.violet : NeoTheme.yellow)
                        .outlined(.black, depth: secondary ? 0 : 2)
                } else if hovering || configuration.isPressed {
                    Rectangle().fill(NeoTheme.surfaceHover)
                }
            }
            .offset(y: configuration.isPressed ? 1 : 0)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .onHover { hovering = $0 }
    }
}
