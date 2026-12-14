import SwiftUI
import CliClaCore

@main
struct CliClaMacApp: App {
    @State private var vm = CleanerViewModel()

    var body: some Scene {
        WindowGroup("CliCla") {
            MainContentView(vm: vm)
                .frame(minWidth: 960, minHeight: 640)
                .task { await vm.startMonitorIfEnabled() }
        }
        .defaultSize(width: 1080, height: 700)

        MenuBarExtra("CliCla", systemImage: "sparkles.rectangle.stack") {
            VStack(alignment: .leading, spacing: 6) {
                if let report = vm.report {
                    Text("Свободно: \(ByteFormat.string(report.metrics.availableBytes))")
                        .font(.headline)
                    Text("К очистке (A): \(ByteFormat.string(report.safeReclaimableBytes, approximate: true))")
                        .font(.caption)
                } else {
                    Text("CliCla — аудит диска")
                        .font(.headline)
                }
                Divider()
                Button("Запустить аудит") {
                    Task { await vm.runScan() }
                }
                Button("Проверить обновления...") {
                    vm.showUpdateSheet = true
                }
                Button("Выйти из CliCla") {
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
            PayloadInspectorSheet(payload: vm.currentPayload)
        }
        .sheet(isPresented: $vm.showUpdateSheet) {
            UpdateSheetView(vm: vm)
        }
        .toolbar {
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
        .alert("Подтвердите реальную очистку", isPresented: $vm.showConfirmRealClean) {
            Button("Отмена", role: .cancel) {}
            Button("Очистить (\(vm.selectedFindings.count) шт.)", role: .destructive) {
                Task { await vm.executeSelectedCleanup() }
            }
        } message: {
            Text("Выбранные объекты (\(ByteFormat.string(vm.selectedBytes, approximate: true))) будут перенесены в Корзину или очищены штатными командами. Операция запишется в Audit Log.")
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
        case .uninstaller: return vm.installedApps.isEmpty ? nil : vm.installedApps.count
        case .launchAgents:
            let broken = vm.launchAgents.filter { !$0.programExists }.count
            return broken > 0 ? broken : nil
        case .monitor: return vm.monitorAlerts.isEmpty ? nil : vm.monitorAlerts.count
        default: return nil
        }
    }
}
