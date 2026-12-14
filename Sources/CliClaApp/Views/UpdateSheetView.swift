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
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Обновления CliCla", "CliCla Updates"))
                        .font(.title2.bold())
                    Text(t(
                        "Запущена: v\(CliClaVersion.runningVersion()) • Установлена в /Applications: \(CliClaVersion.installedOnDiskVersion().map { "v\($0)" } ?? "не установлена")",
                        "Running: v\(CliClaVersion.runningVersion()) • Installed in /Applications: \(CliClaVersion.installedOnDiskVersion().map { "v\($0)" } ?? "not installed")"
                    ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(t("Закрыть", "Close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            // Restart Required banner (disk already newer than running memory!)
            if case .restartRequired(let running, let installed) = vm.githubUpdateStatus {
                HStack {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("Требуется перезапуск", "Restart Required"))
                            .font(.headline)
                        Text(t(
                            "В /Applications уже установлена v\(installed), но запущена v\(running).",
                            "v\(installed) is already installed in /Applications, while v\(running) is running."
                        ))
                            .font(.caption)
                    }
                    Spacer()
                    Button(t("Перезапустить", "Restart")) {
                        vm.relaunchInstalledApp()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(12)
                .background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            }

            // 1. Local Repo Updater (update.sh — VPNGuard style)
            GroupBox(t("Локальный репозиторий (update.sh — атомарная сборка и перезапуск)", "Local Repository (update.sh — atomic build & relaunch)")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField(t("Путь к папке репозитория CliCla", "Path to local CliCla repository"), text: $vm.sourceRepoPath)
                            .textFieldStyle(.roundedBorder)
                        Button(t("Выбрать...", "Browse...")) {
                            vm.pickSourceRepoFolder()
                        }
                        Button {
                            Task { await vm.checkLocalRepoUpdate() }
                        } label: {
                            Label(t("Проверить", "Check"), systemImage: "arrow.clockwise")
                        }
                        .disabled(vm.isCheckingUpdates || vm.isUpdatingApp)
                    }

                    if let check = vm.localRepoCheck {
                        HStack(spacing: 12) {
                            Image(systemName: check.updateAvailable ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(check.updateAvailable ? .blue : .green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(check.updateAvailable
                                     ? t(
                                         "Доступно обновление из репозитория (v\(check.workspaceVersion), commit \(check.headCommit))",
                                         "Update available from repository (v\(check.workspaceVersion), commit \(check.headCommit))"
                                     )
                                     : t(
                                         "Установлена актуальная сборка (v\(check.workspaceVersion), хэш \(check.currentAppHash))",
                                         "Up-to-date build installed (v\(check.workspaceVersion), hash \(check.currentAppHash))"
                                     ))
                                    .font(.subheadline.weight(.medium))
                                Text(t(
                                    "Установлено: \(check.installedAppHash.isEmpty ? "—" : check.installedAppHash) • Workspace: \(check.currentAppHash)\(check.localDirty ? " • есть локальные правки" : "")",
                                    "Installed: \(check.installedAppHash.isEmpty ? "—" : check.installedAppHash) • Workspace: \(check.currentAppHash)\(check.localDirty ? " • local changes" : "")"
                                ))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                Task { await vm.runLocalRepoUpdate(force: !check.updateAvailable) }
                            } label: {
                                Text(
                                    vm.isUpdatingApp
                                        ? t("Обновляю...", "Updating...")
                                        : (check.updateAvailable ? t("Обновить и перезапустить", "Update & Restart") : t("Пересобрать", "Rebuild"))
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(vm.isUpdatingApp)
                        }
                    }

                    if !vm.updateLogOutput.isEmpty {
                        ScrollView {
                            Text(vm.updateLogOutput)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                        }
                        .frame(maxHeight: 140)
                        .background(.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(6)
            }

            // 2. GitHub Releases Updater
            GroupBox(t("GitHub Releases (прямая дистрибуция + SHA-256 / Ed25519)", "GitHub Releases (direct distribution + SHA-256 / Ed25519)")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField(t("owner/repo (например: KoraVex/CliCla)", "owner/repo (e.g. KoraVex/CliCla)"), text: $vm.githubRepoSlug)
                            .textFieldStyle(.roundedBorder)
                        Button(t("Проверить GitHub", "Check GitHub")) {
                            Task { await vm.checkGitHubRelease() }
                        }
                        .disabled(vm.isCheckingUpdates)
                    }

                    switch vm.githubUpdateStatus {
                    case .upToDate(let installed):
                        Label(
                            t("GitHub Releases: актуальна v\(installed).", "GitHub Releases: v\(installed) is up to date."),
                            systemImage: "checkmark.circle.fill"
                        )
                            .font(.caption)
                            .foregroundStyle(.green)
                    case .updateAvailable(let info, let installed):
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t(
                                    "Доступен релиз \(info.tagName) (установлена v\(installed))",
                                    "Release \(info.tagName) available (installed v\(installed))"
                                ))
                                    .font(.subheadline.bold())
                                if !info.body.isEmpty {
                                    Text(info.body.prefix(160))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if info.assetDownloadURL?.lowercased().hasSuffix(".zip") == true {
                                Button(
                                    vm.isUpdatingApp
                                        ? t("Устанавливаю...", "Installing...")
                                        : t("Установить \(info.tagName)", "Install \(info.tagName)")
                                ) {
                                    Task { await vm.installGitHubRelease(info) }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(vm.isUpdatingApp)
                            }
                            if let url = URL(string: info.htmlURL) {
                                Link("GitHub", destination: url)
                                    .buttonStyle(.bordered)
                            }
                        }
                    case .notConfigured:
                        Text(t(
                            "Укажите GitHub-репозиторий `owner/repo` для проверки публичных релизов.",
                            "Enter a GitHub repository (`owner/repo`) to check public releases."
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .failed(let msg):
                        Text(t("Ошибка GitHub: \(msg)", "GitHub error: \(msg)"))
                            .font(.caption)
                            .foregroundStyle(.red)
                    case .restartRequired:
                        EmptyView()
                    case nil:
                        EmptyView()
                    }
                }
                .padding(6)
            }
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: 420)
        .task {
            await vm.checkLocalRepoUpdate()
        }
    }
}
