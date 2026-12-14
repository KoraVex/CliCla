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
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("Виртуальные машины", "Virtual Machines"))
                            .font(.headline)
                        Text(t(
                            "Parallels, UTM, VMware Fusion, VirtualBox, Tart и Docker Desktop. Запущенные VM помечаются и защищены от случайного удаления.",
                            "Parallels, UTM, VMware Fusion, VirtualBox, Tart, and Docker Desktop. Running VMs are flagged and protected."
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await vm.scanVMImages() }
                    } label: {
                        Label(
                            vm.isScanningVMs ? t("Сканирую...", "Scanning...") : t("Обновить", "Refresh"),
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isScanningVMs)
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

                    Text("\(items.count) • \(ByteFormat.string(totalBytes, approximate: true))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)

            Divider()

            if items.isEmpty && !vm.isScanningVMs {
                ContentUnavailableView(
                    t("Виртуальных машин не найдено", "No Virtual Machines Found"),
                    systemImage: "desktopcomputer",
                    description: Text(t(
                        "Сканируются ~/Parallels, UTM, VMware Fusion, VirtualBox, ~/.tart/vms и Docker.raw.",
                        "Scans ~/Parallels, UTM, VMware Fusion, VirtualBox, ~/.tart/vms, and Docker.raw."
                    ))
                )
            } else {
                List(items) { rec in
                    HStack(spacing: 12) {
                        Image(systemName: "desktopcomputer")
                            .font(.title3)
                            .foregroundStyle(rec.isRunning ? .orange : .blue)
                            .frame(width: 24)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(rec.name)
                                    .font(.headline)
                                Text(rec.hypervisor.rawValue)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(.blue.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.blue)
                                if rec.isRunning {
                                    Text(t("Запущена", "Running"))
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(.orange.opacity(0.18), in: Capsule())
                                        .foregroundStyle(.orange)
                                }
                            }
                            Text(rec.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Text(ByteFormat.string(rec.allocatedBytes, approximate: true))
                            .font(.headline.monospacedDigit())

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rec.path)])
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)

                        Button(role: .destructive) {
                            vmPendingTrash = rec
                        } label: {
                            Label(vm.isDryRun ? "Dry-Run" : t("В Корзину", "Trash"), systemImage: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .tint(vm.isDryRun ? .blue : .red)
                        .disabled(rec.isRunning || vm.isCleaning)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle(t("Виртуальные машины", "Virtual Machines"))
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
                    vm.isDryRun ? "Dry-Run" : t("В Корзину (\(ByteFormat.string(rec.allocatedBytes, approximate: true)))", "Move to Trash (\(ByteFormat.string(rec.allocatedBytes, approximate: true)))"),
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
