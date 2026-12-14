import SwiftUI
import AppKit
import CliClaCore

struct UninstallerView: View {
    @Bindable var vm: CleanerViewModel
    @State private var searchText: String = ""
    @State private var selectedApp: InstalledAppRecord?
    @State private var appPendingUninstall: InstalledAppRecord?

    private var filteredApps: [InstalledAppRecord] {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return vm.installedApps
        }
        let q = searchText.lowercased()
        return vm.installedApps.filter {
            $0.name.lowercased().contains(q) || $0.bundleId.lowercased().contains(q)
        }
    }

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Умный деинсталлятор", "Smart Uninstaller"))
                        .font(.headline)
                    Text(t(
                        "Находит связанные файлы по CFBundleIdentifier, Containers, Preferences и LaunchAgents.",
                        "Finds related leftovers by CFBundleIdentifier, Containers, Preferences, and LaunchAgents."
                    ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await vm.scanInstalledApps() }
                } label: {
                    Label(
                        vm.isScanningApps ? t("Сканирую...", "Scanning...") : t("Обновить список", "Refresh List"),
                        systemImage: "arrow.clockwise"
                    )
                }
                .buttonStyle(.bordered)
                .disabled(vm.isScanningApps)
            }
            .padding(16)

            Divider()

            if vm.installedApps.isEmpty && !vm.isScanningApps {
                ContentUnavailableView(
                    t("Список приложений не загружен", "App list not loaded"),
                    systemImage: "app.dashed",
                    description: Text(t(
                        "Нажмите «Обновить список», чтобы проанализировать /Applications и все связанные хвосты в ~/Library.",
                        "Click \"Refresh List\" to scan /Applications and all related leftovers in ~/Library."
                    ))
                )
            } else {
                HSplitView {
                    List(filteredApps, selection: $selectedApp) { app in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(app.name).font(.headline)
                                    if app.isRunning {
                                        Text(t("Запущено", "Running"))
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(.green.opacity(0.18), in: Capsule())
                                            .foregroundStyle(.green)
                                    }
                                }
                                Text("\(app.bundleId) • \(t("хвостов", "leftovers")): \(app.relatedPaths.count)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(ByteFormat.string(app.totalBytes))
                                .font(.subheadline.monospacedDigit())
                        }
                        .tag(app)
                        .padding(.vertical, 3)
                    }
                    .listStyle(.inset)
                    .frame(minWidth: 320)

                    if let app = selectedApp {
                        appDetailPane(app)
                    } else {
                        ContentUnavailableView(
                            t("Выберите приложение", "Select an App"),
                            systemImage: "sidebar.left",
                            description: Text(t(
                                "Справа появятся все его файлы и хвосты в ~/Library.",
                                "All app files and leftovers in ~/Library will appear here."
                            ))
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .searchable(text: $searchText, prompt: t("Поиск по имени или Bundle ID...", "Search by name or Bundle ID..."))
        .navigationTitle(t("Деинсталлятор", "Uninstaller"))
        .task {
            if vm.installedApps.isEmpty {
                await vm.scanInstalledApps()
            }
        }
        .alert(t("Удалить приложение и все его хвосты?", "Uninstall app and all leftovers?"), isPresented: Binding(
            get: { appPendingUninstall != nil },
            set: { if !$0 { appPendingUninstall = nil } }
        )) {
            Button(t("Отмена", "Cancel"), role: .cancel) { appPendingUninstall = nil }
            if let app = appPendingUninstall {
                Button(
                    vm.isDryRun
                        ? t("Dry-Run удаления", "Dry-Run Uninstall")
                        : t("В Корзину (\(ByteFormat.string(app.totalBytes)))", "Move to Trash (\(ByteFormat.string(app.totalBytes)))"),
                    role: .destructive
                ) {
                    Task {
                        await vm.uninstallApp(app)
                        selectedApp = nil
                        appPendingUninstall = nil
                    }
                }
            }
        } message: {
            if let app = appPendingUninstall {
                Text(t(
                    "\(app.name).app и \(app.relatedPaths.count) связанных файлов/папок будут \(vm.isDryRun ? "проверены в режиме Dry-Run" : "перенесены в Корзину (можно восстановить)").",
                    "\(app.name).app and \(app.relatedPaths.count) related files/folders will be \(vm.isDryRun ? "checked in Dry-Run mode" : "moved to Trash (recoverable)")."
                ))
            }
        }
    }

    private func appDetailPane(_ app: InstalledAppRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.name).font(.title2.bold())
                    Text(app.bundleId)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Text(app.appPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.appPath)])
                } label: {
                    Label("Finder", systemImage: "folder")
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 16) {
                Label("\(t("Приложение", "App")): \(ByteFormat.string(app.appBytes))", systemImage: "app.fill")
                Label("\(t("Хвосты", "Leftovers")) (\(app.relatedPaths.count)): \(ByteFormat.string(app.totalBytes - app.appBytes))", systemImage: "tray.full")
                Label("\(t("Всего", "Total")): \(ByteFormat.string(app.totalBytes))", systemImage: "sum")
                    .bold()
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if app.isRunning {
                HStack {
                    Label(
                        t("Приложение сейчас запущено — закройте его перед удалением.", "App is currently running — quit it before uninstalling."),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                    Spacer()
                    Button(t("Закрыть приложение", "Quit App")) {
                        vm.requestGracefulQuit(bundleId: app.bundleId)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Divider()

            Text(t("Связанные файлы и хвосты в ~/Library", "Related files and leftovers in ~/Library"))
                .font(.subheadline.weight(.semibold))

            if app.relatedPaths.isEmpty {
                Text(t("Связанных хвостов в ~/Library не обнаружено.", "No related leftovers found in ~/Library."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(app.relatedPaths) { art in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(art.kind).font(.caption.bold())
                            Text(art.path)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Text(ByteFormat.string(art.bytes))
                            .font(.caption.monospacedDigit())
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: art.path)])
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .listStyle(.inset)
            }

            HStack {
                Spacer()
                Button(role: .destructive) {
                    appPendingUninstall = app
                } label: {
                    Label(
                        vm.isDryRun
                            ? t("Dry-Run: удалить \(app.name)", "Dry-Run: uninstall \(app.name)")
                            : t("Удалить \(app.name) и хвосты в Корзину", "Move \(app.name) and leftovers to Trash"),
                        systemImage: "trash"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(vm.isDryRun ? .blue : .red)
                .disabled(app.isRunning || vm.isCleaning)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
