import SwiftUI
import AppKit
import CliClaCore

struct UninstallerView: View {
    @Bindable var vm: CleanerViewModel
    @State private var reviewingLeftovers = false
    @State private var searchText: String = ""
    @State private var chosen = Set<String>()
    private func chosenBytes(_ app: InstalledAppRecord) -> Int64 {
        app.appBytes + app.relatedPaths.filter { chosen.contains($0.path) }.reduce(0) { $0 + $1.bytes }
    }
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
        let totalBytes = filteredApps.reduce(Int64(0)) { $0 + $1.totalBytes }

        VStack(spacing: 0) {
            NeoPageHeader(
                glyph: .appBox,
                title: t("Деинсталлятор", "App Uninstaller"),
                subtitle: t(
                    "Находит связанные файлы по CFBundleIdentifier в Containers, Preferences, Caches и LaunchAgents.",
                    "Finds related files by CFBundleIdentifier in Containers, Preferences, Caches, and LaunchAgents."
                ),
                metric: filteredApps.isEmpty ? nil : "\(filteredApps.count) · \(ByteFormat.string(totalBytes))",
                accent: NeoTheme.cobalt
            ) {
                Button(t("Остатки…", "Leftovers…")) { reviewingLeftovers = true }
                    .disabled(vm.isScanningApps || vm.isCleaning)
                NeoButton(
                    title: vm.isScanningApps ? t("СКАН...", "SCAN...") : t("Обновить", "Refresh"),
                    icon: .refresh,
                    variant: .secondary,
                    compact: true,
                    disabled: vm.isScanningApps
                ) {
                    chosen.removeAll()
                    selectedApp = nil
                    Task { await vm.scanInstalledApps() }
                }
            }

            if vm.installedApps.isEmpty && vm.isScanningApps {
                ProgressView(t("Поиск…", "Searching…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.installedApps.isEmpty {
                NeoEmptyState(
                    glyph: .appBox,
                    title: t("Список приложений не загружен", "App List Not Loaded"),
                    description: t(
                        "Сканирует /Applications и находит связанные хвосты в ~/Library.",
                        "Scans /Applications and locates related leftovers in ~/Library."
                    )
                )
            } else {
                HStack(spacing: 0) {
                    // Left App List Pane
                    VStack(spacing: 0) {
                        NeoSearchField(text: $searchText, placeholder: t("Имя или Bundle ID...", "Name or Bundle ID..."))
                            .padding(12)

                        Rectangle().fill(NeoTheme.border).frame(height: 1.5)

                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(filteredApps) { app in
                                    let isSel = selectedApp?.id == app.id
                                    Button {
                                        chosen.removeAll()
                                        selectedApp = app
                                    } label: {
                                        NeoRowCard(accentBar: app.isRunning ? NeoTheme.phosphor : nil, isSelected: isSel) {
                                            HStack(spacing: 10) {
                                                NeoAppIconView(appPath: app.appPath, size: 26)

                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: 5) {
                                                        Text(app.name)
                                                            .font(NeoTheme.heading(12.5))
                                                            .foregroundStyle(NeoTheme.ink)
                                                            .lineLimit(1)
                                                        if app.protected {
                                                            NeoTag(text: t("ЗАЩИТА", "LOCKED"), color: NeoTheme.slate)
                                                        } else if app.isRunning {
                                                            NeoTag(text: t("ЗАПУЩЕНО", "RUN"), color: NeoTheme.phosphor)
                                                        }
                                                    }
                                                    Text("\(t("хвостов", "leftovers")): \(app.relatedPaths.count)")
                                                        .font(NeoTheme.micro(10))
                                                        .foregroundStyle(NeoTheme.inkMuted)
                                                }
                                                Spacer()
                                                Text(ByteFormat.string(app.totalBytes))
                                                    .font(NeoTheme.label(11.5).monospacedDigit())
                                                    .foregroundStyle(NeoTheme.ink)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(12)
                        }
                    }
                    .frame(width: 340)
                    .background(NeoTheme.surfaceInset)

                    Rectangle().fill(NeoTheme.border).frame(width: 2)

                    // Right Inspector Pane
                    if let app = selectedApp {
                        appDetailPane(app)
                    } else {
                        NeoEmptyState(
                            glyph: .appBox,
                            title: t("Выберите приложение", "Select an App"),
                            description: t(
                                "Справа появятся бандл и все связанные файлы из ~/Library.",
                                "The app bundle and all related files in ~/Library will appear here."
                            )
                        )
                    }
                }
            }
        }
        .sheet(isPresented: $reviewingLeftovers) { LeftoverReviewView(vm: vm) }
        .task(id: vm.requestedAppPath) {
            if let path = vm.requestedAppPath {
                chosen.removeAll()
                selectedApp = nil
                searchText = ""
                await vm.scanInstalledApps()
                selectedApp = vm.installedApps.first { $0.appPath == path }
                if selectedApp == nil { vm.errorBanner = t("Приложение недоступно", "App unavailable") }
                vm.requestedAppPath = nil
            } else if vm.installedApps.isEmpty {
                await vm.scanInstalledApps()
            }
        }
        .alert(t("Удалить приложение и выбранные объекты?", "Uninstall app and selected items?"), isPresented: Binding(
            get: { appPendingUninstall != nil },
            set: { if !$0 { appPendingUninstall = nil } }
        )) {
            Button(t("Отмена", "Cancel"), role: .cancel) { appPendingUninstall = nil }
            if let app = appPendingUninstall {
                Button(
                    t("В Корзину (\(ByteFormat.string(chosenBytes(app))))", "Move to Trash (\(ByteFormat.string(chosenBytes(app))))"),
                    role: .destructive
                ) {
                    let approved = chosen
                    Task {
                        await vm.uninstallApp(app, including: approved)
                        selectedApp = nil
                        appPendingUninstall = nil
                    }
                }
            }
        } message: {
            if let app = appPendingUninstall {
                Text(t(
                    "\(app.name).app и \(chosen.count) связанных файлов/папок будут перенесены в Корзину (можно восстановить).",
                    "\(app.name).app and \(chosen.count) related files/folders will be moved to Trash (recoverable)."
                ))
            }
        }
    }

    private func appDetailPane(_ app: InstalledAppRecord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                NeoPanel(title: t("ИНСПЕКТОР ПРИЛОЖЕНИЯ", "APP INSPECTOR"), badge: ByteFormat.string(app.totalBytes), padding: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 12) {
                            NeoAppIconView(appPath: app.appPath, size: 42)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(app.name)
                                    .font(NeoTheme.display(17))
                                    .foregroundStyle(NeoTheme.ink)
                                Text(app.bundleId)
                                    .font(NeoTheme.micro(11))
                                    .foregroundStyle(NeoTheme.inkMuted)
                                Text(app.appPath)
                                    .font(NeoTheme.micro(10))
                                    .foregroundStyle(NeoTheme.inkMuted)
                                    .lineLimit(1)
                            }
                            Spacer()
                            NeoButton(title: t("ОТКРЫТЬ", "FINDER"), icon: .folder, variant: .secondary, compact: true) {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.appPath)])
                            }
                        }

                        HStack(spacing: 10) {
                            statBox(t("БАНДЛ", "BUNDLE"), ByteFormat.string(app.appBytes))
                            statBox("\(t("ХВОСТЫ", "LEFTOVERS")) (\(app.relatedPaths.count))", ByteFormat.string(app.totalBytes - app.appBytes))
                            statBox(t("ВСЕГО", "TOTAL"), ByteFormat.string(app.totalBytes))
                        }

                        if !app.protected && app.isRunning {
                            HStack(spacing: 10) {
                                NeoIcon(glyph: .warning, size: 15, color: NeoTheme.amber)
                                Text(t("Приложение запущено — закройте перед удалением.", "App is running — quit before uninstalling."))
                                    .font(NeoTheme.body(11.5))
                                    .foregroundStyle(NeoTheme.amber)
                                Spacer()
                                NeoButton(title: t("ЗАКРЫТЬ", "QUIT APP"), variant: .secondary, compact: true) {
                                    vm.requestGracefulQuit(bundleId: app.bundleId)
                                }
                            }
                            .padding(10)
                            .background(NeoTheme.amber.opacity(0.12))
                            .overlay(Rectangle().strokeBorder(NeoTheme.amber, lineWidth: 1.5))
                        }

                        HStack {
                            Spacer()
                            NeoButton(
                                title: t("УДАЛИТЬ \(app.name.uppercased()) В КОРЗИНУ", "TRASH \(app.name.uppercased())"),
                                icon: .trash,
                                variant: .danger,
                                disabled: app.protected || app.isRunning || vm.isCleaning
                            ) {
                                appPendingUninstall = app
                            }
                        }
                    }
                }

                NeoPanel(
                    title: t("СВЯЗАННЫЕ ФАЙЛЫ В ~/LIBRARY", "RELATED FILES IN ~/LIBRARY"),
                    badge: "\(app.relatedPaths.count)",
                    padding: 12
                ) {
                    if app.relatedPaths.isEmpty {
                        Text(t("Связанных хвостов в ~/Library не обнаружено.", "No related leftovers found in ~/Library."))
                            .font(NeoTheme.body(12, weight: .regular))
                            .foregroundStyle(NeoTheme.inkMuted)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(app.relatedPaths) { art in
                                NeoRowCard {
                                    HStack(spacing: 10) {
                                        Toggle(art.path, isOn: Binding(get: { chosen.contains(art.path) }, set: {
                                            if $0 { chosen.insert(art.path) } else { chosen.remove(art.path) }
                                        })).labelsHidden().disabled(art.identity == nil || app.isRunning || vm.isCleaning)
                                        VStack(alignment: .leading, spacing: 2) {
                                            NeoTag(text: L10n.artifactKind(art.kind, lang: vm.language), color: NeoTheme.slate)
                                            Text(art.path)
                                                .font(NeoTheme.micro(10.5))
                                                .foregroundStyle(NeoTheme.inkMuted)
                                                .lineLimit(2)
                                        }
                                        Spacer()
                                        Text(ByteFormat.string(art.bytes))
                                            .font(NeoTheme.label(11.5).monospacedDigit())
                                            .foregroundStyle(NeoTheme.ink)
                                        NeoButton(title: "", icon: .folder, variant: .secondary, compact: true) {
                                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: art.path)])
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func statBox(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(NeoTheme.micro(9.5))
                .foregroundStyle(NeoTheme.inkMuted)
            Text(value)
                .font(NeoTheme.heading(13).monospacedDigit())
                .foregroundStyle(NeoTheme.ink)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NeoTheme.surfaceInset)
        .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 1.5))
    }
}
