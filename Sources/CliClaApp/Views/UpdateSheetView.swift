import SwiftUI
import AppKit
import CliClaCore

struct UpdateSheetView: View {
    @Bindable var vm: CleanerViewModel
    @Environment(\.dismiss) private var dismiss

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(t("Обновления CliCla", "CliCla updates"))
                        .font(NeoTheme.display(16))
                        .foregroundStyle(NeoTheme.ink)
                    Text(t(
                        "Запущена: v\(CliClaVersion.runningVersion()) · /Applications: \(CliClaVersion.installedOnDiskVersion().map { "v\($0)" } ?? "нет")",
                        "Running: v\(CliClaVersion.runningVersion()) · /Applications: \(CliClaVersion.installedOnDiskVersion().map { "v\($0)" } ?? "none")"
                    ))
                    .font(NeoTheme.micro(10.5))
                    .foregroundStyle(NeoTheme.inkMuted)
                }
                Spacer()
                NeoButton(title: t("Закрыть", "Close"), icon: .close, variant: .secondary, compact: true) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if case .restartRequired(let running, let installed) = vm.githubUpdateStatus {
                        NeoPanel(title: t("ТРЕБУЕТСЯ ПЕРЕЗАПУСК", "RESTART REQUIRED"), accent: NeoTheme.amber, padding: 12) {
                            HStack {
                                NeoIcon(glyph: .warning, size: 18, color: NeoTheme.amber)
                                Text(t(
                                    "В /Applications уже установлена v\(installed), но запущена v\(running).",
                                    "v\(installed) is installed in /Applications while v\(running) is running."
                                ))
                                .font(NeoTheme.body(12))
                                Spacer()
                                NeoButton(title: t("Перезапустить", "Restart"), variant: .primary, compact: true) {
                                    vm.relaunchInstalledApp()
                                }
                            }
                        }
                    }

                    NeoPanel(title: t("ЛОКАЛЬНЫЙ РЕПОЗИТОРИЙ // UPDATE.SH", "LOCAL REPOSITORY // UPDATE.SH"), accent: NeoTheme.cobalt, padding: 12) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                TextField(t("Путь к папке репозитория CliCla", "Path to local CliCla repository"), text: $vm.sourceRepoPath)
                                    .textFieldStyle(.plain)
                                    .font(NeoTheme.body(12))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(NeoTheme.surfaceInset)
                                    .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 1.5))

                                NeoButton(title: t("Выбрать", "Browse"), variant: .secondary, compact: true) {
                                    vm.pickSourceRepoFolder()
                                }
                                NeoButton(
                                    title: t("Проверить", "Check"),
                                    icon: .refresh,
                                    variant: .secondary,
                                    compact: true,
                                    disabled: vm.isCheckingUpdates || vm.isUpdatingApp
                                ) {
                                    Task { await vm.checkLocalRepoUpdate() }
                                }
                            }

                            if let check = vm.localRepoCheck {
                                HStack(spacing: 10) {
                                    NeoIcon(
                                        glyph: check.updateAvailable ? .update : .check,
                                        size: 16,
                                        color: check.updateAvailable ? NeoTheme.cobalt : NeoTheme.phosphor
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(check.updateAvailable
                                             ? t("Доступно обновление (v\(check.workspaceVersion), \(check.headCommit))", "Update available (v\(check.workspaceVersion), \(check.headCommit))")
                                             : t("Установлена актуальная сборка (v\(check.workspaceVersion))", "Up-to-date build installed (v\(check.workspaceVersion))"))
                                        .font(NeoTheme.heading(12))
                                        Text(t(
                                            "УСТАНОВЛЕНО: \(check.installedAppHash.isEmpty ? "—" : check.installedAppHash) · КОД: \(check.currentAppHash)\(check.localDirty ? " · ПРАВКИ" : "")",
                                            "INST: \(check.installedAppHash.isEmpty ? "—" : check.installedAppHash) · WORK: \(check.currentAppHash)\(check.localDirty ? " · DIRTY" : "")"
                                        ))
                                            .font(NeoTheme.micro(10))
                                            .foregroundStyle(NeoTheme.inkMuted)
                                    }
                                    Spacer()
                                    NeoButton(
                                        title: vm.isUpdatingApp
                                            ? t("Обновляю...", "Updating...")
                                            : (check.updateAvailable ? t("Обновить и перезапустить", "Update & restart") : t("Пересобрать", "Rebuild")),
                                        icon: .update,
                                        variant: .primary,
                                        compact: true,
                                        disabled: vm.isUpdatingApp
                                    ) {
                                        Task { await vm.runLocalRepoUpdate(force: !check.updateAvailable) }
                                    }
                                }
                            }

                            if !vm.updateLogOutput.isEmpty {
                                ScrollView {
                                    Text(vm.updateLogOutput)
                                        .font(NeoTheme.micro(10.5))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(8)
                                }
                                .frame(maxHeight: 130)
                                .background(NeoTheme.surfaceInset)
                                .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 1.5))
                            }
                        }
                    }

                    NeoPanel(title: t("РЕЛИЗЫ GITHUB // SHA-256 + ED25519", "GITHUB RELEASES // SHA-256 + ED25519"), padding: 12) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                TextField("owner/repo", text: $vm.githubRepoSlug)
                                    .textFieldStyle(.plain)
                                    .font(NeoTheme.body(12))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(NeoTheme.surfaceInset)
                                    .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 1.5))

                                NeoButton(
                                    title: t("Проверить GitHub", "Check GitHub"),
                                    variant: .secondary,
                                    compact: true,
                                    disabled: vm.isCheckingUpdates
                                ) {
                                    Task { await vm.checkGitHubRelease() }
                                }
                            }

                            switch vm.githubUpdateStatus {
                            case .upToDate(let installed):
                                Text(t("GitHub Releases: актуальна v\(installed).", "GitHub Releases: v\(installed) is up to date."))
                                    .font(NeoTheme.micro(11))
                                    .foregroundStyle(NeoTheme.phosphor)
                            case .updateAvailable(let info, let installed):
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(t("Доступен релиз \(info.tagName) (установлена v\(installed))", "Release \(info.tagName) available (installed v\(installed))"))
                                            .font(NeoTheme.heading(12))
                                        if !info.body.isEmpty {
                                            Text(info.body.prefix(160))
                                                .font(NeoTheme.micro(10.5))
                                                .foregroundStyle(NeoTheme.inkMuted)
                                        }
                                    }
                                    Spacer()
                                    if info.assetDownloadURL?.lowercased().hasSuffix(".zip") == true {
                                        NeoButton(
                                            title: vm.isUpdatingApp ? t("Устанавливаю...", "Installing...") : t("Установить \(info.tagName)", "Install \(info.tagName)"),
                                            variant: .primary,
                                            compact: true,
                                            disabled: vm.isUpdatingApp
                                        ) {
                                            Task { await vm.installGitHubRelease(info) }
                                        }
                                    }
                                    if let url = URL(string: info.htmlURL) {
                                        Link("GitHub", destination: url)
                                            .font(NeoTheme.label(11))
                                    }
                                }
                            case .notConfigured:
                                Text(t("Укажите GitHub-репозиторий owner/repo.", "Enter a GitHub repository owner/repo."))
                                    .font(NeoTheme.micro(11))
                                    .foregroundStyle(NeoTheme.inkMuted)
                            case .failed(let msg):
                                Text(t("Ошибка GitHub: \(msg)", "GitHub error: \(msg)"))
                                    .font(NeoTheme.micro(11))
                                    .foregroundStyle(NeoTheme.crimson)
                            case .restartRequired, nil:
                                EmptyView()
                            }
                        }
                    }
                }.padding(5)
            }
        }
        .padding(20)
        .frame(width: 720).frame(maxHeight: 530).fixedSize(horizontal: false, vertical: true)
        .neoSheet()
        .task {
            await vm.checkLocalRepoUpdate()
        }
    }
}
