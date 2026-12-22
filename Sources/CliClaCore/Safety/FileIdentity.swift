import Darwin
import Foundation

/// Snapshot captured when a finding is created. Birth time distinguishes reused inodes.
/// Directory contents can legitimately change after another confirmed item is removed.
public struct FileIdentity: Codable, Sendable, Hashable {
    private let device: dev_t
    private let inode: ino_t
    private let type: mode_t
    private let createdSeconds: Int
    private let createdNanoseconds: Int
    private let modifiedSeconds: Int?
    private let modifiedNanoseconds: Int?
    private let length: off_t?

    public init?(path: String) {
        var info = stat()
        guard path.hasPrefix("/"), !path.utf8.contains(0), lstat(path, &info) == 0 else { return nil }
        self.init(info)
    }

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        type = info.st_mode & S_IFMT
        createdSeconds = info.st_birthtimespec.tv_sec
        createdNanoseconds = info.st_birthtimespec.tv_nsec
        modifiedSeconds = type == S_IFREG ? info.st_mtimespec.tv_sec : nil
        modifiedNanoseconds = type == S_IFREG ? info.st_mtimespec.tv_nsec : nil
        length = type == S_IFREG ? info.st_size : nil
    }
}

extension Finding {
    /// A file the user picked by hand. Always Risk B, always the Trash, never preselected.
    public static func manualTrash(path: String, name: String, category: String, bytes: Int64,
                                   explanation: String, identity: FileIdentity?) -> Finding {
        Finding(path: path, displayName: name, category: category, estimatedBytes: bytes, risk: .review,
                source: .deterministicRule, explanation: explanation,
                consequence: "Будет перенесено в Корзину (можно восстановить).",
                action: .moveToTrash, isSelected: false).matchingSnapshot(identity)
    }

    /// Specialized scanners and AI can produce a finding long after the inventory.
    /// Never adopt a replacement found by the later Finding initializer.
    func matchingSnapshot(_ identity: FileIdentity?) -> Finding {
        guard identity == nil || scannedIdentity != identity else { return self }
        var blocked = self
        blocked.isSelected = false
        blocked.isBlockedBySafety = true
        blocked.warnings.append("Исходный объект изменился или недоступен. Повторите сканирование.")
        return blocked
    }
}
