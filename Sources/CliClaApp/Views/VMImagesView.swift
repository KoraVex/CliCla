import SwiftUI
import AppKit
import CliClaCore

struct VMImagesView: View {
    @Bindable var vm: CleanerViewModel
    @State private var selectedHypervisor: VMHypervisor? = nil
    @State private var vmPendingTrash: VMImageRecord?

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    private var filteredVMs: [VMImageRecord] {
        vm.vmImages.filter { rec in
            if let hv = selectedHypervisor, rec.hypervisor != hv { return false }
            return true
        }
    }

    var body: some View {
        let items = filteredVMs
        let totalBytes = items.reduce(Int64(0)) { $0 + $1.allocatedBytes }

        VStack(spacing: 0) {
            NeoPageHeader(
                glyph: .monitor,
                title: t("Виртуальные машины", "Virtual Machines"),
                subtitle: t(
                    "Parallels, UTM, VMware Fusion, VirtualBox, Tart и Docker Desktop. Запущенные машины защищены.",
                    "Parallels, UTM, VMware Fusion, VirtualBox, Tart, and Docker Desktop. Running VMs are protected."
                ),
                metric: items.isEmpty ? nil : "\(items.count) · \(ByteFormat.string(totalBytes, approximate: true))",
                accent: NeoTheme.cobalt
            ) {
                ScanButton(vm: vm, scan: .machines, title: t("Обновить", "Refresh"), running: vm.isScanningVMs, icon: .refresh, variant: .primary) {
                    Task { await vm.scanVMImages() }
                }
            }

            HStack {
                NeoSelect(label: t("Программа", "App"),
                          options: [(Optional<VMHypervisor>.none, t("Все", "All"))]
                              + VMHypervisor.allCases.map { (Optional($0), $0.rawValue) },
                          selection: $selectedHypervisor)
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(NeoTheme.surfaceInset)
            .overlay(
                VStack {
                    Spacer()
                    Rectangle().fill(NeoTheme.border).frame(height: 1.5)
                }
            )

            if items.isEmpty && vm.isScanningVMs {
                NeoLoading(title: t("Поиск…", "Searching…"))
            } else if items.isEmpty {
                NeoEmptyState(
                    glyph: .monitor,
                    title: t("Виртуальных машин не найдено", "No Virtual Machines Found"),
                    description: t(
                        "Проверены папки ~/Parallels, UTM, VMware Fusion, VirtualBox, ~/.tart/vms и Docker.raw.",
                        "Scans ~/Parallels, UTM, VMware Fusion, VirtualBox, ~/.tart/vms, and Docker.raw."
                    )
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { rec in
                            let accent = rec.isRunning ? NeoTheme.amber : NeoTheme.cobalt
                            NeoRowCard(accentBar: accent) {
                                HStack(spacing: 12) {
                                    NeoIcon(glyph: .monitor, size: 17, color: accent)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(rec.name)
                                                .font(NeoTheme.heading(13))
                                                .foregroundStyle(NeoTheme.ink)
                                            NeoTag(text: rec.hypervisor.rawValue, color: NeoTheme.cobalt)
                                            if rec.isRunning {
                                                NeoTag(text: t("ЗАПУЩЕНА", "RUNNING"), color: NeoTheme.amber, inverted: true)
                                            }
                                        }
                                        if !rec.isRemovable {
                                            Text(t("Здесь все контейнеры и тома Docker. Очищайте их командой docker system prune.",
                                                   "This holds all Docker containers and volumes. Clean them with docker system prune."))
                                                .font(NeoTheme.body(12)).foregroundStyle(NeoTheme.inkMuted)
                                        }
                                        Text(rec.path)
                                            .font(NeoTheme.micro(11))
                                            .foregroundStyle(NeoTheme.inkMuted)
                                            .lineLimit(1)
                                            .textSelection(.enabled)
                                    }

                                    Spacer()

                                    Text(ByteFormat.string(rec.allocatedBytes, approximate: true))
                                        .font(NeoTheme.heading(13.5).monospacedDigit())
                                        .foregroundStyle(NeoTheme.ink)

                                    NeoButton(title: "", icon: .folder, variant: .secondary, compact: true) {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rec.path)])
                                    }
                                    .help(t("Показать в Finder", "Reveal in Finder"))

                                    NeoButton(
                                        title: t("В Корзину", "Trash"),
                                        icon: .trash,
                                        variant: .danger,
                                        compact: true,
                                        disabled: rec.isRunning || !rec.isRemovable || vm.isCleaning
                                    ) {
                                        vmPendingTrash = rec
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
            if vm.vmImages.isEmpty {
                await vm.scanVMImages()
            }
        }
        .neoConfirm(t("Перенести виртуальную машину в Корзину?", "Move VM image to Trash?"), isPresented: Binding(
            get: { vmPendingTrash != nil }, set: { if !$0 { vmPendingTrash = nil } }),
            confirm: t("В Корзину", "Move to Trash") + " (\(ByteFormat.string(vmPendingTrash?.allocatedBytes ?? 0, approximate: true)))",
            language: vm.language,
            message: vmPendingTrash.map { "\($0.hypervisor.rawValue): \($0.name)" } ?? "") {
            if let rec = vmPendingTrash { Task { await vm.trashVMImage(rec) } }
        }
    }
}
