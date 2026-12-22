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
        let brokenCount = vm.launchAgents.filter { !$0.programExists }.count

        VStack(spacing: 0) {
            NeoPageHeader(
                glyph: .bolt,
                title: t("Автозагрузка", "Launch Agents"),
                subtitle: t(
                    "Пользовательские агенты в ~/Library/LaunchAgents. Битые агенты сверху; выгрузка через `launchctl bootout`.",
                    "User agents in ~/Library/LaunchAgents. Broken agents listed first; unloading runs `launchctl bootout`."
                ),
                metric: vm.launchAgents.isEmpty
                    ? nil
                    : (brokenCount > 0 ? "\(vm.launchAgents.count) · \(brokenCount) \(t("БИТЫХ", "BROKEN"))" : "\(vm.launchAgents.count)"),
                accent: brokenCount > 0 ? NeoTheme.crimson : NeoTheme.cobalt
            ) {
                NeoButton(title: t("Обновить", "Refresh"), icon: .refresh, variant: .secondary, compact: true) {
                    Task { await vm.refreshLaunchAgents() }
                }
            }

            if vm.launchAgents.isEmpty {
                NeoEmptyState(
                    glyph: .bolt,
                    title: t("Агентов не найдено", "No Launch Agents Found"),
                    description: t(
                        "В ~/Library/LaunchAgents нет пользовательских .plist файлов.",
                        "There are no user .plist files in ~/Library/LaunchAgents."
                    )
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(vm.launchAgents) { agent in
                            let accent = !agent.programExists ? NeoTheme.crimson : (agent.isLoaded ? NeoTheme.phosphor : NeoTheme.slate)
                            NeoRowCard(accentBar: accent) {
                                HStack(alignment: .top, spacing: 12) {
                                    NeoIcon(
                                        glyph: !agent.programExists ? .warning : .bolt,
                                        size: 16,
                                        color: accent
                                    )
                                    .padding(.top, 2)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(agent.label)
                                                .font(NeoTheme.heading(13))
                                                .foregroundStyle(NeoTheme.ink)
                                            if !agent.programExists {
                                                NeoTag(text: t("БИТЫЙ", "BROKEN"), color: NeoTheme.crimson, inverted: true)
                                            } else if agent.isLoaded {
                                                NeoTag(text: t("АКТИВЕН", "ACTIVE"), color: NeoTheme.phosphor)
                                            }
                                            if agent.keepAlive {
                                                NeoTag(text: t("АВТОРЕСТАРТ", "KEEPALIVE"), color: NeoTheme.amber)
                                            }
                                            if agent.runAtLoad {
                                                NeoTag(text: t("ПРИ ВХОДЕ", "RUN AT LOAD"), color: NeoTheme.cobalt)
                                            }
                                        }
                                        if let prog = agent.programPath {
                                            Text(prog)
                                                .font(NeoTheme.micro(11))
                                                .foregroundStyle(agent.programExists ? NeoTheme.inkMuted : NeoTheme.crimson)
                                                .lineLimit(1)
                                                .textSelection(.enabled)
                                        }
                                        Text(agent.plistPath)
                                            .font(NeoTheme.micro(10))
                                            .foregroundStyle(NeoTheme.inkMuted.opacity(0.8))
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    NeoButton(title: "", icon: .folder, variant: .secondary, compact: true) {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: agent.plistPath)])
                                    }
                                    .help(t("Показать в Finder", "Reveal in Finder"))

                                    NeoButton(
                                        title: t("ВЫГРУЗИТЬ", "UNLOAD"),
                                        icon: .trash,
                                        variant: .danger,
                                        compact: true
                                    ) {
                                        agentPendingRemoval = agent
                                    }
                                }
                            }
                        }
                    }
                    .padding(18)
                }
            }
        }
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
                Button(t("Выгрузить и в Корзину", "Unload & Move to Trash"), role: .destructive) {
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
}
