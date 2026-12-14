import SwiftUI
import CliClaCore

@main
struct CliClaMacApp: App {
    @State private var vm = CleanerViewModel()

    var body: some Scene {
        WindowGroup("CliCla") {
            MainContentView(vm: vm)
                .frame(minWidth: 960, minHeight: 640)
                .task {
                    await vm.startMonitorIfEnabled()
                    await vm.refreshTrashSize()
                    vm.checkScheduledReminderIfDue()
                }
        }
        .defaultSize(width: 1080, height: 700)

        MenuBarExtra("CliCla", systemImage: "sparkles.rectangle.stack") {
            VStack(alignment: .leading, spacing: 6) {
                if let report = vm.report {
                    Text("\(L10n.t("Свободно", "Free", lang: vm.language)): \(ByteFormat.string(report.metrics.availableBytes))")
                        .font(.headline)
                    Text("\(L10n.t("К очистке (A)", "Safe to clean (A)", lang: vm.language)): \(ByteFormat.string(report.safeReclaimableBytes, approximate: true))")
                        .font(.caption)
                } else {
                    Text(L10n.t("CliCla — аудит диска", "CliCla — Disk Audit", lang: vm.language))
                        .font(.headline)
                }
                Divider()
                Button(L10n.t("Запустить аудит", "Run Disk Audit", lang: vm.language)) {
                    Task { await vm.runScan() }
                }
                if let report = vm.report, report.safeReclaimableBytes > 0 {
                    Button(
                        vm.isDryRun
                            ? L10n.t("Dry-Run: очистить Группу A", "Dry-Run: Clean Group A", lang: vm.language)
                            : L10n.t("Очистить Группу A (\(ByteFormat.string(report.safeReclaimableBytes, approximate: true)))", "Clean Group A (\(ByteFormat.string(report.safeReclaimableBytes, approximate: true)))", lang: vm.language)
                    ) {
                        NSApplication.shared.activate(ignoringOtherApps: true)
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

    var body: some View {
        NavigationSplitView {
            List(SidebarSection.allCases, selection: $vm.selectedSection) { section in
                HStack {
                    Label(L10n.sectionTitle(section, lang: vm.language), systemImage: section.icon)
                    Spacer()
                    if let badge = badgeCount(for: section), badge > 0 {
                        Text("\(badge)")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.secondary.opacity(0.2), in: Capsule())
                    }
                }
                .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 235)
        } detail: {
            VStack(spacing: 0) {
                detailContent
                Divider()
                bottomActionBar
            }
        }
        .sheet(isPresented: $vm.showPayloadInspector) {
            PayloadInspectorSheet(payload: vm.currentPayload, language: vm.language)
        }
        .sheet(isPresented: $vm.showUpdateSheet) {
            UpdateSheetView(vm: vm)
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    Task { await vm.runScan() }
                } label: {
                    Label(
                        L10n.t("Сканировать", "Scan", lang: vm.language),
                        systemImage: "magnifyingglass"
                    )
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(vm.isScanning)
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    vm.showUpdateSheet = true
                } label: {
                    Label(
                        L10n.t("Обновления", "Updates", lang: vm.language),
                        systemImage: (vm.localRepoCheck?.updateAvailable == true) ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath"
                    )
                }
            }
        }
        .alert(L10n.t("Подтвердите реальную очистку", "Confirm Real Cleanup", lang: vm.language), isPresented: $vm.showConfirmRealClean) {
            Button(L10n.t("Отмена", "Cancel", lang: vm.language), role: .cancel) {}
            Button(
                L10n.t("Очистить (\(vm.selectedFindings.count) шт.)", "Clean (\(vm.selectedFindings.count) items)", lang: vm.language),
                role: .destructive
            ) {
                Task { await vm.executeSelectedCleanup() }
            }
        } message: {
            Text(L10n.t(
                "Выбранные объекты (\(ByteFormat.string(vm.selectedBytes, approximate: true))) будут перенесены в Корзину или очищены штатными командами. Операция запишется в Audit Log.",
                "Selected items (\(ByteFormat.string(vm.selectedBytes, approximate: true))) will be moved to Trash or cleaned via native commands. All actions are recorded in the Audit Log.",
                lang: vm.language
            ))
        }
    }

    @ViewBuilder
    private var detailContent: some View {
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

    private var bottomActionBar: some View {
        HStack(spacing: 14) {
            Toggle(isOn: $vm.isDryRun) {
                Label(
                    L10n.t("Dry-Run (симуляция)", "Dry-Run (simulation)", lang: vm.language),
                    systemImage: vm.isDryRun ? "shield.checkered" : "flame.fill"
                )
                    .foregroundStyle(vm.isDryRun ? .blue : .orange)
            }
            .toggleStyle(.switch)

            Spacer()

            if vm.copiedScriptToast {
                Text(L10n.t("Скрипт скопирован!", "Script copied!", lang: vm.language))
                    .font(.caption.bold())
                    .foregroundStyle(.green)
            }

            Button {
                vm.copyShellScriptToClipboard()
            } label: {
                Label(L10n.t("Скопировать скрипт", "Copy Script", lang: vm.language), systemImage: "terminal")
            }
            .buttonStyle(.bordered)
            .disabled(vm.findings.isEmpty)

            Button {
                if vm.isDryRun {
                    Task { await vm.executeSelectedCleanup() }
                } else {
                    vm.showConfirmRealClean = true
                }
            } label: {
                Text(vm.isDryRun
                     ? "Dry-Run (\(vm.selectedFindings.count) • \(ByteFormat.string(vm.selectedBytes, approximate: true)))"
                     : "\(L10n.t("Очистить", "Clean", lang: vm.language)) (\(vm.selectedFindings.count) • \(ByteFormat.string(vm.selectedBytes, approximate: true)))")
            }
            .buttonStyle(.borderedProminent)
            .tint(vm.isDryRun ? .blue : .red)
            .disabled(vm.selectedFindings.isEmpty || vm.isCleaning)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func badgeCount(for section: SidebarSection) -> Int? {
        switch section {
        case .safe: return vm.findings(for: .safe).count
        case .review: return vm.findings(for: .review).count
        case .personal: return vm.findings(for: .personal).count
        case .grayZone: return vm.report?.grayZoneNodes.count
        case .spaceLens: return nil
        case .largeFiles: return vm.largeFiles.isEmpty ? nil : vm.largeFiles.count
        case .duplicates: return vm.duplicateGroups.isEmpty ? nil : vm.duplicateGroups.count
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
