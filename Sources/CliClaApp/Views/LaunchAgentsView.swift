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
                title: t("Автозагрузка", "Startup Items"),
                subtitle: t(
                    "Программы, которые запускаются сами в фоне. Сверху те, у которых файл уже удалён.",
                    "Programs that start by themselves in the background. Those with a missing file are listed first."
                ),
                metric: vm.launchAgents.isEmpty
                    ? nil
                    : (brokenCount > 0 ? "\(vm.launchAgents.count) · \(brokenCount) \(t("БЕЗ ПРОГРАММЫ", "MISSING APP"))" : "\(vm.launchAgents.count)"),
                accent: brokenCount > 0 ? NeoTheme.crimson : NeoTheme.cobalt
            ) {
                NeoButton(title: t("Обновить", "Refresh"), icon: .refresh, variant: .secondary, compact: true) {
                    Task { await vm.refreshLaunchAgents() }
                }
            }

            if !vm.launchAgentsLoaded {
                NeoLoading(title: t("Поиск…", "Searching…"))
            } else if vm.launchAgents.isEmpty {
                NeoEmptyState(
                    glyph: .bolt,
                    title: t("Таких программ нет", "No Launch Agents Found"),
                    description: t(
                        "Ни одна программа не добавляла себя в автозагрузку.",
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
                                                NeoTag(text: t("ПРОГРАММА УДАЛЕНА", "APP MISSING"), color: NeoTheme.crimson, inverted: true)
                                            } else if agent.isLoaded {
                                                NeoTag(text: t("РАБОТАЕТ", "RUNNING"), color: NeoTheme.phosphor)
                                            }
                                            if agent.keepAlive {
                                                NeoTag(text: t("ПЕРЕЗАПУСКАЕТСЯ САМА", "RESTARTS ITSELF"), color: NeoTheme.amber)
                                            }
                                            if agent.runAtLoad {
                                                NeoTag(text: t("ПРИ ВХОДЕ", "AT LOGIN"), color: NeoTheme.cobalt)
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
                                        title: t("Отключить", "Turn off"),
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
        .neoConfirm(t("Отключить автозапуск?", "Turn off this startup item?"), isPresented: Binding(
            get: { agentPendingRemoval != nil }, set: { if !$0 { agentPendingRemoval = nil } }),
            confirm: t("Отключить", "Turn off"), language: vm.language,
            message: agentPendingRemoval.map { agent in
                t("«\(agent.label)» перестанет запускаться сама. Файл автозапуска будет перенесён в Корзину, его можно вернуть.",
                  "`launchctl bootout` will run for \(agent.label) and its .plist file will be moved to Trash.")
            } ?? "") {
            if let agent = agentPendingRemoval { Task { await vm.removeLaunchAgent(agent) } }
        }
    }
}
