import Foundation
import Darwin

/// Where a moved item came from and what exactly was moved.
/// A receipt read back from disk proves nothing by itself: `restore` checks every part again.
public struct TrashReceipt: Codable, Sendable {
    public let original: String
    private let trashed: String
    private let item: FileIdentity
    private let parent: FileIdentity
    private let trash: FileIdentity

    init?(original: String, trashed: String, expected: FileIdentity, parent: FileIdentity) {
        guard original != trashed, FileIdentity(path: trashed) == expected,
              let trash = FileIdentity(path: (trashed as NSString).deletingLastPathComponent) else { return nil }
        self.original = original
        self.trashed = trashed
        self.item = expected
        self.parent = parent
        self.trash = trash
    }

    enum State { case present, gone, unknown }

    /// `unknown` when macOS hides the Trash: such a record must not be forgotten.
    var state: State {
        var info = stat()
        guard lstat(trashed, &info) == 0 else { return errno == ENOENT || errno == ENOTDIR ? .gone : .unknown }
        return FileIdentity(info) == item ? .present : .gone
    }

    /// Only real Trash folders: the receipt may come from a file that someone edited.
    var isInTrash: Bool {
        let parts = (trashed as NSString).deletingLastPathComponent.split(separator: "/")
        return parts.last == ".Trash" || (parts.count >= 2 && parts[parts.count - 2] == ".Trashes")
    }

    /// Pin both parent directories and never overwrite a recreated cache or file.
    public func restore() throws {
        let source = trashed as NSString
        let destination = original as NSString
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY
        guard SafetyGuard().stopReason(original) == nil else { throw CocoaError(.fileWriteNoPermission) }
        let from = open(source.deletingLastPathComponent, flags)
        guard from >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
        defer { close(from) }
        let to = open(destination.deletingLastPathComponent, flags)
        guard to >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(to) }
        var a = stat(), b = stat(), entry = stat()
        guard fstat(from, &a) == 0, FileIdentity(a) == trash,
              fstat(to, &b) == 0, FileIdentity(b) == parent,
              fstatat(from, source.lastPathComponent, &entry, AT_SYMLINK_NOFOLLOW) == 0,
              FileIdentity(entry) == item, SafetyGuard().isPathSafeToMutate(trashed).safe else {
            throw CocoaError(.fileReadUnknown)
        }
        guard renameatx_np(from, source.lastPathComponent, to, destination.lastPathComponent,
                           UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

/// An item CliCla moved to the Trash, in this session or an earlier one.
public struct TrashRecord: Codable, Sendable, Identifiable {
    public let id: String
    public let date: Date
    public let bytes: Int64
    public let receipt: TrashReceipt
    public var path: String { receipt.original }

    init(bytes: Int64, receipt: TrashReceipt) {
        id = UUID().uuidString
        date = Date()
        self.bytes = bytes
        self.receipt = receipt
    }
}

/// Keeps receipts next to the audit log, so an item can be put back after a restart.
public actor TrashHistory {
    private let filePath: String
    private static let limit = 2000

    public init(filePath: String) { self.filePath = filePath }

    public init(auditLogPath: String) {
        filePath = ((auditLogPath as NSString).deletingLastPathComponent as NSString).appendingPathComponent("trash.json")
    }

    func record(_ moved: [TrashRecord]) {
        guard !moved.isEmpty else { return }
        save(Array((load() + moved).suffix(Self.limit)))
    }

    /// Newest first. Items that left the Trash are forgotten.
    public func records() -> [TrashRecord] {
        let all = load()
        let kept = all.filter { $0.receipt.state != .gone }
        if kept.count != all.count { save(kept) }
        return kept.reversed()
    }

    public func restore(_ record: TrashRecord) throws {
        guard record.receipt.isInTrash else { throw CocoaError(.fileReadNoPermission) }
        try record.receipt.restore()
        save(load().filter { $0.id != record.id })
    }

    private func load() -> [TrashRecord] {
        guard let data = FileManager.default.contents(atPath: filePath) else { return [] }
        return (try? JSONDecoder().decode([TrashRecord].self, from: data)) ?? []
    }

    private func save(_ records: [TrashRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: URL(fileURLWithPath: filePath), options: .atomic)
        chmod(filePath, S_IRUSR | S_IWUSR)
    }
}
