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
                    "Parallels, UTM, VMware Fusion, VirtualBox, Tart и Docker Desktop. Запущенные VM защищены.",
                    "Parallels, UTM, VMware Fusion, VirtualBox, Tart, and Docker Desktop. Running VMs are protected."
                ),
                metric: items.isEmpty ? nil : "\(items.count) · \(ByteFormat.string(totalBytes, approximate: true))",
                accent: NeoTheme.cobalt
            ) {
                NeoButton(
                    title: vm.isScanningVMs ? t("СКАН...", "SCAN...") : t("Обновить", "Refresh"),
                    icon: .refresh,
                    variant: .primary,
                    compact: true,
                    disabled: vm.isScanningVMs
                ) {
                    Task { await vm.scanVMImages() }
                }
            }

            HStack {
                Picker(t("Гипервизор", "Hypervisor"), selection: $selectedHypervisor) {
                    Text(t("Все", "All")).tag(Optional<VMHypervisor>.none)
                    ForEach(VMHypervisor.allCases) { hv in
                        Text(hv.rawValue).tag(Optional(hv))
                    }
                }
                .frame(maxWidth: 240)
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
                ProgressView(t("Поиск…", "Searching…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                NeoEmptyState(
                    glyph: .monitor,
                    title: t("Виртуальных машин не найдено", "No Virtual Machines Found"),
                    description: t(
                        "Сканируются ~/Parallels, UTM, VMware Fusion, VirtualBox, ~/.tart/vms и Docker.raw.",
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
                                        title: t("УДАЛИТЬ", "TRASH"),
                                        icon: .trash,
                                        variant: .danger,
                                        compact: true,
                                        disabled: rec.isRunning || vm.isCleaning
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
        .alert(t("Перенести образ VM в Корзину?", "Move VM image to Trash?"), isPresented: Binding(
            get: { vmPendingTrash != nil },
            set: { if !$0 { vmPendingTrash = nil } }
        )) {
            Button(t("Отмена", "Cancel"), role: .cancel) { vmPendingTrash = nil }
            if let rec = vmPendingTrash {
                Button(
                    t("В Корзину (\(ByteFormat.string(rec.allocatedBytes, approximate: true)))", "Move to Trash (\(ByteFormat.string(rec.allocatedBytes, approximate: true)))"),
                    role: .destructive
                ) {
                    Task {
                        await vm.trashVMImage(rec)
                        vmPendingTrash = nil
                    }
                }
            }
        } message: {
            if let rec = vmPendingTrash {
                Text("\(rec.hypervisor.rawValue): \(rec.name)")
            }
        }
    }
}
