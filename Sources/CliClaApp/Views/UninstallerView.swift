import SwiftUI
import AppKit
import CliClaCore

struct UninstallerView: View {
    @Bindable var vm: CleanerViewModel
    @State private var reviewingLeftovers = false
    @State private var searchText: String = ""
    @State private var chosen = Set<String>()
    private func chosenBytes(_ app: InstalledAppRecord) -> Int64 {
        (app.needsAdministrator ? 0 : app.appBytes) + app.relatedPaths.filter { chosen.contains($0.path) }.reduce(0) { $0 + $1.bytes }
    }
    @State private var selectedApp: InstalledAppRecord?
    @State private var appPendingUninstall: InstalledAppRecord?

    private func relatedCount(_ app: InstalledAppRecord) -> some View {
        Text("\(t("связано", "related")): \(app.relatedPaths.count)")
            .font(NeoTheme.micro(10)).foregroundStyle(NeoTheme.inkMuted)
    }

    @ViewBuilder private func stateTag(_ app: InstalledAppRecord) -> some View {
        if app.protected {
            NeoTag(text: t("ЗАЩИЩЕНО", "PROTECTED"), color: NeoTheme.slate)
        } else if app.isRunning {
            NeoTag(text: t("ОТКРЫТО", "OPEN"), color: NeoTheme.phosphor)
        }
    }

    /// Why CliCla cannot remove the app itself, and what to do instead.
    private func manualRemoval(_ app: InstalledAppRecord) -> String? {
        if app.bundleId.lowercased() == "com.clicla.app" {
            return t("Это сама CliCla. Чтобы удалить её, закройте программу и перетащите её в Корзину в Finder.",
                     "This is CliCla itself. To remove it, quit the app and drag it to the Trash in Finder.")
        }
        if app.bundleId.lowercased().hasPrefix("com.apple.") {
            return t("Программы Apple CliCla не удаляет. Если она вам не нужна, перетащите её в Корзину в Finder.",
                     "CliCla does not remove Apple apps. If you do not need this one, drag it to the Trash in Finder.")
        }
        if app.protected {
            return t("У программы нет идентификатора, поэтому CliCla не может надёжно найти её файлы и не удаляет её. Перетащите программу в Корзину в Finder.",
                     "This app has no identifier, so CliCla cannot reliably find its files and does not remove it. Drag the app to the Trash in Finder.")
        }
        guard app.needsAdministrator else { return nil }
        return app.relatedPaths.isEmpty
            ? t("Эту программу установили для всех пользователей, и для её удаления нужен пароль администратора. Перетащите её в Корзину в Finder: macOS спросит пароль.",
                "This app was installed for all users, so removing it needs an administrator password. Drag it to the Trash in Finder: macOS will ask for the password.")
            : t("Эту программу установили для всех пользователей, и для её удаления нужен пароль администратора. Сначала отметьте ниже связанные файлы и перенесите их, затем перетащите программу в Корзину в Finder: macOS спросит пароль.",
                "This app was installed for all users, so removing it needs an administrator password. First select and move its related files below, then drag the app to the Trash in Finder: macOS will ask for the password.")
    }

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
                title: t("Удаление программ", "App Uninstaller"),
                subtitle: t(
                    "Удаляет программу вместе с её настройками, кэшами и другими файлами.",
                    "Removes an app together with its settings, caches and other files."
                ),
                metric: filteredApps.isEmpty ? nil : "\(filteredApps.count) · \(ByteFormat.string(totalBytes))",
                accent: NeoTheme.cobalt
            ) {
                NeoButton(title: t("Остатки…", "Leftovers…"), compact: true) { reviewingLeftovers = true }
                    .disabled(vm.isScanningApps || vm.isCleaning)
                ScanButton(vm: vm, scan: .apps, title: t("Обновить", "Refresh"), running: vm.isScanningApps, icon: .refresh, variant: .secondary) {
                    chosen.removeAll()
                    selectedApp = nil
                    Task { await vm.scanInstalledApps() }
                }
            }

            if vm.installedApps.isEmpty && vm.isScanningApps {
                NeoLoading(title: t("Поиск…", "Searching…"))
            } else if vm.installedApps.isEmpty {
                NeoEmptyState(
                    glyph: .appBox,
                    title: t("Список программ не загружен", "App List Not Loaded"),
                    description: t(
                        "CliCla найдёт программы и файлы, которые они хранят отдельно.",
                        "CliCla finds apps and the files they keep elsewhere."
                    )
                )
            } else {
                HStack(spacing: 0) {
                    // Left App List Pane
                    VStack(spacing: 0) {
                        NeoSearchField(text: $searchText, placeholder: t("Поиск программы...", "Search apps..."))
                            .padding(12)

                        Rectangle().fill(NeoTheme.border).frame(height: 1.5)

                        ScrollView {
                            LazyVStack(spacing: 6) {
                                if filteredApps.isEmpty {
                                    Text(t("Ничего не найдено", "Nothing found"))
                                        .font(NeoTheme.body(12)).foregroundStyle(NeoTheme.inkMuted)
                                        .frame(maxWidth: .infinity).padding(.top, 24)
                                }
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
                                                    Text(app.name)
                                                        .font(NeoTheme.heading(12.5))
                                                        .foregroundStyle(NeoTheme.ink)
                                                        .lineLimit(1)
                                                    // A protected app has no list of related files.
                                                    // Large text in a narrow column keeps the tag and drops the count.
                                                    ViewThatFits(in: .horizontal) {
                                                        HStack(spacing: 5) { if !app.protected { relatedCount(app) }; stateTag(app) }
                                                        HStack { stateTag(app) }
                                                    }
                                                    .lineLimit(1)
                                                }
                                                Spacer()
                                                Text(ByteFormat.string(app.totalBytes))
                                                    .lineLimit(1).fixedSize()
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
                    .frame(width: 320)
                    .background(NeoTheme.surfaceInset)

                    Rectangle().fill(NeoTheme.border).frame(width: 2)

                    // Right Inspector Pane
                    if let app = selectedApp {
                        appDetailPane(app)
                    } else {
                        NeoEmptyState(
                            glyph: .appBox,
                            title: t("Выберите программу", "Select an App"),
                            description: t(
                                "Здесь появятся все связанные с ней файлы.",
                                "The app and all its related files will appear here."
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
        .neoConfirm(appPendingUninstall?.needsAdministrator == true
                    ? t("Удалить выбранные файлы?", "Remove selected files?")
                    : t("Удалить программу и выбранные файлы?", "Uninstall app and selected items?"), isPresented: Binding(
            get: { appPendingUninstall != nil }, set: { if !$0 { appPendingUninstall = nil } }),
            confirm: t("В Корзину", "Move to Trash") + " (\(ByteFormat.string(appPendingUninstall.map(chosenBytes) ?? 0)))",
            language: vm.language,
            message: appPendingUninstall.map { app in
                app.needsAdministrator
                ? t("В Корзину будут перенесены файлы программы \(app.name): \(chosen.count). Их можно вернуть. Сама программа останется.",
                    "Files of \(app.name) to move to the Trash: \(chosen.count). They can be restored. The app itself stays.")
                : t("В Корзину будут перенесены \(app.name).app и связанные объекты: \(chosen.count). Их можно вернуть.",
                  "\(app.name).app and \(chosen.count) related items will be moved to Trash (recoverable).")
            } ?? "") {
            if let app = appPendingUninstall {
                let approved = chosen
                Task {
                    await vm.uninstallApp(app, including: approved)
                    selectedApp = nil
                }
            }
        }
    }

    private func appDetailPane(_ app: InstalledAppRecord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                NeoPanel(title: t("О ПРОГРАММЕ", "APP DETAILS"), badge: ByteFormat.string(app.totalBytes), padding: 14) {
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
                            NeoButton(title: t("Открыть", "Finder"), icon: .folder, variant: .secondary, compact: true) {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.appPath)])
                            }
                        }

                        HStack(spacing: 10) {
                            statBox(t("ПРОГРАММА", "APP"), ByteFormat.string(app.appBytes))
                            statBox("\(t("СВЯЗАННЫЕ ФАЙЛЫ", "RELATED FILES")) (\(app.relatedPaths.count))", ByteFormat.string(app.totalBytes - app.appBytes))
                            statBox(t("ВСЕГО", "TOTAL"), ByteFormat.string(app.totalBytes))
                        }

                        if !app.protected && app.isRunning {
                            HStack(spacing: 10) {
                                NeoIcon(glyph: .warning, size: 15, color: NeoTheme.amber)
                                Text(t("Приложение запущено — закройте перед удалением.", "App is running — quit before uninstalling."))
                                    .font(NeoTheme.body(11.5))
                                    .foregroundStyle(NeoTheme.amber)
                                Spacer()
                                NeoButton(title: t("Закрыть", "Quit app"), variant: .secondary, compact: true) {
                                    vm.requestGracefulQuit(bundleId: app.bundleId)
                                }
                            }
                            .padding(10)
                            .background(NeoTheme.amber.opacity(0.12))
                            .overlay(Rectangle().strokeBorder(NeoTheme.amber, lineWidth: 1.5))
                        }

                        if let notice = manualRemoval(app) {
                            Text(notice)
                                .font(NeoTheme.body(12)).foregroundStyle(NeoTheme.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack {
                            Spacer()
                            NeoButton(
                                title: app.needsAdministrator ? t("Выбранные файлы в Корзину", "Move selected files to Trash")
                                    : t("\(app.name) в Корзину", "Move \(app.name) to Trash"),
                                icon: .trash,
                                variant: .danger,
                                disabled: app.protected || app.isRunning || vm.isCleaning || (app.needsAdministrator && chosen.isEmpty)
                            ) {
                                appPendingUninstall = app
                            }
                        }
                    }
                }

                NeoPanel(
                    title: t("СВЯЗАННЫЕ ФАЙЛЫ", "RELATED FILES"),
                    badge: "\(app.relatedPaths.count)",
                    padding: 12
                ) {
                    if app.relatedPaths.isEmpty {
                        Text(t("Связанных файлов не найдено.", "No related files found."))
                            .font(NeoTheme.body(12, weight: .regular))
                            .foregroundStyle(NeoTheme.inkMuted)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(app.relatedPaths) { art in
                                NeoRowCard {
                                    HStack(spacing: 10) {
                                        NeoCheckRow(title: art.path, showsTitle: false, isOn: Binding(get: { chosen.contains(art.path) }, set: {
                                            if $0 { chosen.insert(art.path) } else { chosen.remove(art.path) }
                                        })).labelsHidden().disabled(art.needsAdministrator || art.identity == nil || app.isRunning || vm.isCleaning)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                NeoTag(text: L10n.artifactKind(art.kind, lang: vm.language), color: NeoTheme.slate)
                                                if art.needsAdministrator {
                                                    NeoTag(text: t("НУЖЕН ПАРОЛЬ, УДАЛИТЕ В FINDER", "NEEDS PASSWORD, REMOVE IN FINDER"), color: NeoTheme.amber)
                                                }
                                            }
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
