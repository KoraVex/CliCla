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

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Умный деинсталлятор")
                        .font(.headline)
                    Text("Находит связанные файлы по CFBundleIdentifier, Containers, Preferences и LaunchAgents.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await vm.scanInstalledApps() }
                } label: {
                    Label(vm.isScanningApps ? "Сканирую..." : "Обновить список", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(vm.isScanningApps)
            }
            .padding(16)

            Divider()

            if vm.installedApps.isEmpty && !vm.isScanningApps {
                ContentUnavailableView(
                    "Список приложений не загружен",
                    systemImage: "app.dashed",
                    description: Text("Нажмите «Обновить список», чтобы проанализировать /Applications и все связанные хвосты в ~/Library.")
                )
            } else {
                HSplitView {
                    List(filteredApps, selection: $selectedApp) { app in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(app.name).font(.headline)
                                    if app.isRunning {
                                        Text("Запущено")
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(.green.opacity(0.18), in: Capsule())
                                            .foregroundStyle(.green)
                                    }
                                }
                                Text("\(app.bundleId) • хвостов: \(app.relatedPaths.count)")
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
                            "Выберите приложение",
                            systemImage: "sidebar.left",
                            description: Text("Справа появятся все его файлы и хвосты в ~/Library.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .searchable(text: $searchText, prompt: "Поиск по имени или Bundle ID...")
        .navigationTitle("Деинсталлятор")
        .task {
            if vm.installedApps.isEmpty {
                await vm.scanInstalledApps()
            }
        }
        .alert("Удалить приложение и все его хвосты?", isPresented: Binding(
            get: { appPendingUninstall != nil },
            set: { if !$0 { appPendingUninstall = nil } }
        )) {
            Button("Отмена", role: .cancel) { appPendingUninstall = nil }
            if let app = appPendingUninstall {
                Button(vm.isDryRun ? "Dry-Run удаления" : "В Корзину (\(ByteFormat.string(app.totalBytes)))", role: .destructive) {
                    Task {
                        await vm.uninstallApp(app)
                        selectedApp = nil
                        appPendingUninstall = nil
                    }
                }
            }
        } message: {
            if let app = appPendingUninstall {
                Text("\(app.name).app и \(app.relatedPaths.count) связанных файлов/папок будут \(vm.isDryRun ? "проверены в режиме Dry-Run" : "перенесены в Корзину (можно восстановить)").")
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
                Label("Приложение: \(ByteFormat.string(app.appBytes))", systemImage: "app.fill")
                Label("Хвосты (\(app.relatedPaths.count)): \(ByteFormat.string(app.totalBytes - app.appBytes))", systemImage: "tray.full")
                Label("Всего: \(ByteFormat.string(app.totalBytes))", systemImage: "sum")
                    .bold()
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if app.isRunning {
                Label("Приложение сейчас запущено — закройте его перед удалением.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Divider()

            Text("Связанные файлы и хвосты в ~/Library")
                .font(.subheadline.weight(.semibold))

            if app.relatedPaths.isEmpty {
                Text("Связанных хвостов в ~/Library не обнаружено.")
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
                        vm.isDryRun ? "Dry-Run: удалить \(app.name)" : "Удалить \(app.name) и хвосты в Корзину",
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
