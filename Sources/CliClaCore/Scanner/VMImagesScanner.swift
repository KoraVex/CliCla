import Foundation

public enum VMHypervisor: String, Codable, Sendable, CaseIterable, Identifiable {
    case parallels = "Parallels"
    case utm = "UTM"
    case vmware = "VMware Fusion"
    case virtualBox = "VirtualBox"
    case tart = "Tart"
    case docker = "Docker Desktop"

    public var id: String { rawValue }
}

public struct VMImageRecord: Identifiable, Codable, Sendable, Hashable {
    public var id: String { path }
    public let name: String
    public let hypervisor: VMHypervisor
    public let scannedIdentity: FileIdentity?
    public let path: String
    public let allocatedBytes: Int64
    public let activeProcesses: [String]

    public var isRunning: Bool { !activeProcesses.isEmpty }
    /// Docker keeps every container and volume in one file. It is cleaned with Docker's own command.
    public var isRemovable: Bool { hypervisor != .docker }

    public init(
        name: String,
        hypervisor: VMHypervisor,
        path: String,
        allocatedBytes: Int64,
        activeProcesses: [String] = []
    ) {
        self.name = name
        self.hypervisor = hypervisor
        self.scannedIdentity = FileIdentity(path: path)
        self.path = path
        self.allocatedBytes = allocatedBytes
        self.activeProcesses = activeProcesses
    }
}

/// Discovers local virtual machine images across Parallels, UTM, VMware Fusion,
/// VirtualBox, Tart, and Docker Desktop, flagging any VM with open file descriptors.
public final class VMImagesScanner: Sendable {
    public init() {}

    public func scan(
        homeDirectory: String = NSHomeDirectory(),
        scanner: DiskScanner = DiskScanner(),
        openFiles: ContextEnricher.OpenFilesSnapshot? = nil,
        token: ScanCancellationToken? = nil
    ) -> [VMImageRecord] {
        let fm = FileManager.default
        var results: [VMImageRecord] = []

        func appendMatchingBundles(in dir: String, suffix: String?, hypervisor: VMHypervisor) {
            guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for entry in entries where !entry.hasPrefix(".") {
                if let suffix, !entry.lowercased().hasSuffix(suffix) { continue }
                let full = (dir as NSString).appendingPathComponent(entry)
                guard let measured = scanner.measurePath(full, token: token),
                      measured.allocatedBytes >= 50 * 1024 * 1024 else { continue }
                let procs = openFiles?.processesUsing(prefix: full) ?? []
                results.append(
                    VMImageRecord(
                        name: entry,
                        hypervisor: hypervisor,
                        path: full,
                        allocatedBytes: measured.allocatedBytes,
                        activeProcesses: procs
                    )
                )
            }
        }

        appendMatchingBundles(in: "\(homeDirectory)/Parallels", suffix: ".pvm", hypervisor: .parallels)
        appendMatchingBundles(in: "\(homeDirectory)/Library/Containers/com.utmapp.UTM/Data/Documents", suffix: ".utm", hypervisor: .utm)
        appendMatchingBundles(in: "\(homeDirectory)/Virtual Machines.localized", suffix: ".vmwarevm", hypervisor: .vmware)
        appendMatchingBundles(in: "\(homeDirectory)/VirtualBox VMs", suffix: nil, hypervisor: .virtualBox)
        appendMatchingBundles(in: "\(homeDirectory)/.tart/vms", suffix: nil, hypervisor: .tart)

        // Docker Desktop disk image
        let dockerPaths = [
            "\(homeDirectory)/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw",
            "\(homeDirectory)/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.qcow2"
        ]
        for dp in dockerPaths where fm.fileExists(atPath: dp) {
            if let measured = scanner.measurePath(dp, token: token), measured.allocatedBytes >= 50 * 1024 * 1024 {
                let procs = openFiles?.processesUsing(prefix: dp) ?? []
                results.append(
                    VMImageRecord(
                        name: (dp as NSString).lastPathComponent,
                        hypervisor: .docker,
                        path: dp,
                        allocatedBytes: measured.allocatedBytes,
                        activeProcesses: procs
                    )
                )
            }
        }

        return results.sorted { $0.allocatedBytes > $1.allocatedBytes }
    }

    public func buildRemovalFinding(for vm: VMImageRecord) -> Finding {
        let warnings = !vm.isRemovable ? ["Внутри все контейнеры и тома Docker. Очистите их командой `docker system prune`."] : vm.isRunning
            ? ["Виртуальная машина сейчас запущена (\(vm.activeProcesses.joined(separator: ", "))) — остановите её перед удалением."]
            : []
        return Finding(
            path: vm.path,
            displayName: "\(vm.hypervisor.rawValue): \(vm.name)",
            category: "Виртуальные машины",
            estimatedBytes: vm.allocatedBytes,
            isApproximateSize: true,
            risk: vm.isRemovable ? .review : .personal,
            source: .userChoice,
            explanation: "Образ виртуальной машины \(vm.hypervisor.rawValue).",
            consequence: "Образ будет перенесён в Корзину (можно восстановить).",
            action: .moveToTrash,
            context: EnrichmentContext(openByProcesses: vm.activeProcesses),
            warnings: warnings,
            isSelected: false
        ).matchingSnapshot(vm.scannedIdentity)
    }
}
