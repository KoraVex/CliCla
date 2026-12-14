import SwiftUI
import AppKit
import CliClaCore

struct UpdateSheetView: View {
    @Bindable var vm: CleanerViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Обновления CliCla")
                        .font(.title2.bold())
                    Text("Запущена: v\(CliClaVersion.runningVersion()) • Установлена в /Applications: \(CliClaVersion.installedOnDiskVersion().map { "v\($0)" } ?? "не установлена")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Закрыть") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            // Restart Required banner (disk already newer than running memory!)
            if case .restartRequired(let running, let installed) = vm.githubUpdateStatus {
                HStack {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Требуется перезапуск")
                            .font(.headline)
                        Text("В /Applications уже установлена v\(installed), но запущена v\(running).")
                            .font(.caption)
                    }
                    Spacer()
                    Button("Перезапустить") {
                        vm.relaunchInstalledApp()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(12)
                .background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            }

            // 1. Local Repo Updater (update.sh — VPNGuard style)
            GroupBox("Локальный репозиторий (update.sh — атомарная сборка и перезапуск)") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField("Путь к папке репозитория CliCla", text: $vm.sourceRepoPath)
                            .textFieldStyle(.roundedBorder)
                        Button("Выбрать...") {
                            vm.pickSourceRepoFolder()
                        }
                        Button {
                            Task { await vm.checkLocalRepoUpdate() }
                        } label: {
                            Label("Проверить", systemImage: "arrow.clockwise")
                        }
                        .disabled(vm.isCheckingUpdates || vm.isUpdatingApp)
                    }

                    if let check = vm.localRepoCheck {
                        HStack(spacing: 12) {
                            Image(systemName: check.updateAvailable ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(check.updateAvailable ? .blue : .green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(check.updateAvailable
                                     ? "Доступно обновление из репозитория (v\(check.workspaceVersion), commit \(check.headCommit))"
                                     : "Установлена актуальная сборка (v\(check.workspaceVersion), хэш \(check.currentAppHash))")
                                    .font(.subheadline.weight(.medium))
                                Text("Установлено: \(check.installedAppHash.isEmpty ? "—" : check.installedAppHash) • Workspace: \(check.currentAppHash)\(check.localDirty ? " • есть локальные правки" : "")")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                Task { await vm.runLocalRepoUpdate(force: !check.updateAvailable) }
                            } label: {
                                Text(vm.isUpdatingApp ? "Обновляю..." : (check.updateAvailable ? "Обновить и перезапустить" : "Пересобрать"))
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
            GroupBox("GitHub Releases (прямая дистрибуция + SHA-256 / Ed25519)") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField("owner/repo (например: username/clicla)", text: $vm.githubRepoSlug)
                            .textFieldStyle(.roundedBorder)
                        Button("Проверить GitHub") {
                            Task { await vm.checkGitHubRelease() }
                        }
                        .disabled(vm.isCheckingUpdates)
                    }

                    switch vm.githubUpdateStatus {
                    case .upToDate(let installed):
                        Label("GitHub Releases: актуальна v\(installed).", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    case .updateAvailable(let info, let installed):
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Доступен релиз \(info.tagName) (установлена v\(installed))")
                                    .font(.subheadline.bold())
                                if !info.body.isEmpty {
                                    Text(info.body.prefix(160))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if info.assetDownloadURL?.lowercased().hasSuffix(".zip") == true {
                                Button(vm.isUpdatingApp ? "Устанавливаю..." : "Установить \(info.tagName)") {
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
                        Text("Укажите GitHub-репозиторий `owner/repo` для проверки публичных релизов.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .failed(let msg):
                        Text("Ошибка GitHub: \(msg)")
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
