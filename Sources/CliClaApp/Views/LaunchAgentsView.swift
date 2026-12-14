import SwiftUI
import AppKit
import CliClaCore

struct LaunchAgentsView: View {
    @Bindable var vm: CleanerViewModel
    @State private var agentPendingRemoval: LaunchAgentItem?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Агенты автозагрузки (~/Library/LaunchAgents)")
                        .font(.headline)
                    Text("Битые агенты (отсутствующий бинарник) подсвечиваются сверху. Выгрузка идёт через `launchctl bootout`.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await vm.refreshLaunchAgents() }
                } label: {
                    Label("Обновить", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
            }
            .padding(16)

            Divider()

            if vm.launchAgents.isEmpty {
                ContentUnavailableView(
                    "Агентов не найдено",
                    systemImage: "bolt.shield",
                    description: Text("В ~/Library/LaunchAgents нет пользовательских .plist файлов.")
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
                                    tagBadge("Битый", color: .red)
                                } else if agent.isLoaded {
                                    tagBadge("Активен", color: .green)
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
                            Label(vm.isDryRun ? "Dry-Run" : "Выгрузить", systemImage: "trash")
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
        .navigationTitle("Автозагрузка")
        .task {
            if vm.launchAgents.isEmpty {
                await vm.refreshLaunchAgents()
            }
        }
        .alert("Выгрузить LaunchAgent?", isPresented: Binding(
            get: { agentPendingRemoval != nil },
            set: { if !$0 { agentPendingRemoval = nil } }
        )) {
            Button("Отмена", role: .cancel) { agentPendingRemoval = nil }
            if let agent = agentPendingRemoval {
                Button(vm.isDryRun ? "Dry-Run" : "Выгрузить и в Корзину", role: .destructive) {
                    Task {
                        await vm.removeLaunchAgent(agent)
                        agentPendingRemoval = nil
                    }
                }
            }
        } message: {
            if let agent = agentPendingRemoval {
                Text("Будет выполнено `launchctl bootout` для \(agent.label), а файл .plist перенесён в Корзину.")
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
