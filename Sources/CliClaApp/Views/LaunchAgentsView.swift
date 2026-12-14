import SwiftUI
import AppKit
import CliClaCore

struct LaunchAgentsView: View {
    @Bindable var vm: CleanerViewModel
    @State private var agentPendingRemoval: LaunchAgentItem?

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Агенты автозагрузки (~/Library/LaunchAgents)", "Launch Agents (~/Library/LaunchAgents)"))
                        .font(.headline)
                    Text(t(
                        "Битые агенты (отсутствующий бинарник) подсвечиваются сверху. Выгрузка идёт через `launchctl bootout`.",
                        "Broken agents (missing binary) are highlighted at the top. Unloading uses `launchctl bootout`."
                    ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await vm.refreshLaunchAgents() }
                } label: {
                    Label(t("Обновить", "Refresh"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
            }
            .padding(16)

            Divider()

            if vm.launchAgents.isEmpty {
                ContentUnavailableView(
                    t("Агентов не найдено", "No Launch Agents Found"),
                    systemImage: "bolt.shield",
                    description: Text(t(
                        "В ~/Library/LaunchAgents нет пользовательских .plist файлов.",
                        "There are no user .plist files in ~/Library/LaunchAgents."
                    ))
                )
            } else {
                List(vm.launchAgents) { agent in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: agent.programExists ? (agent.isLoaded ? "bolt.circle.fill" : "bolt.circle") : "exclamationmark.triangle.fill")
                            .font(.title3)
                            .foregroundStyle(!agent.programExists ? .red : (agent.isLoaded ? .green : .secondary))
                            .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(agent.label).font(.headline)
                                if !agent.programExists {
                                    tagBadge(t("Битый", "Broken"), color: .red)
                                } else if agent.isLoaded {
                                    tagBadge(t("Активен", "Active"), color: .green)
                                }
                                if agent.keepAlive {
                                    tagBadge("KeepAlive", color: .orange)
                                }
                                if agent.runAtLoad {
                                    tagBadge("RunAtLoad", color: .blue)
                                }
                            }
                            if let prog = agent.programPath {
                                Text(prog)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(agent.programExists ? Color.secondary : Color.red)
                                    .textSelection(.enabled)
                            }
                            Text(agent.plistPath)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }

                        Spacer()

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: agent.plistPath)])
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)

                        Button(role: .destructive) {
                            agentPendingRemoval = agent
                        } label: {
                            Label(vm.isDryRun ? "Dry-Run" : t("Выгрузить", "Unload"), systemImage: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .tint(vm.isDryRun ? .blue : .red)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle(t("Автозагрузка", "Launch Agents"))
        .task {
            if vm.launchAgents.isEmpty {
                await vm.refreshLaunchAgents()
            }
        }
        .alert(t("Выгрузить LaunchAgent?", "Unload LaunchAgent?"), isPresented: Binding(
            get: { agentPendingRemoval != nil },
            set: { if !$0 { agentPendingRemoval = nil } }
        )) {
            Button(t("Отмена", "Cancel"), role: .cancel) { agentPendingRemoval = nil }
            if let agent = agentPendingRemoval {
                Button(vm.isDryRun ? "Dry-Run" : t("Выгрузить и в Корзину", "Unload & Move to Trash"), role: .destructive) {
                    Task {
                        await vm.removeLaunchAgent(agent)
                        agentPendingRemoval = nil
                    }
                }
            }
        } message: {
            if let agent = agentPendingRemoval {
                Text(t(
                    "Будет выполнено `launchctl bootout` для \(agent.label), а файл .plist перенесён в Корзину.",
                    "`launchctl bootout` will run for \(agent.label) and its .plist file will be moved to Trash."
                ))
            }
        }
    }

    private func tagBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}
