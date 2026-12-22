import Foundation
import Darwin

/// A short-lived receipt from FileManager. Cannot be constructed from imported JSON.
public struct TrashReceipt: Sendable {
    private let original: String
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

    /// Pin both parent directories and never overwrite a recreated cache or file.
    public func restore() throws {
        let source = trashed as NSString
        let destination = original as NSString
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY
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
