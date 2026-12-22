import Foundation
import Darwin

/// Inspects physical APFS block extents via `fcntl(fd, F_LOG2PHYS_EXT, &info)`
/// so APFS clones (`cp -c`, `pnpm`, VM layers) sharing the exact same physical
/// block offsets on disk are deduplicated accurately when measuring reclaimable space.
public final class APFSExtentAnalyzer: Sendable {
    public struct PhysicalExtent: Hashable, Sendable {
        public let dev: dev_t
        public let offset: off_t
        public let length: off_t

        public init(dev: dev_t, offset: off_t, length: off_t) {
            self.dev = dev
            self.offset = offset
            self.length = length
        }
    }

    public struct CloneAnalysis: Sendable, Equatable {
        public let totalLogicalAllocatedBytes: Int64
        public let uniquePhysicalBytes: Int64
        public let sharedCloneBytes: Int64
        public let inspectedFiles: Int

        public var hasSharedClones: Bool { sharedCloneBytes > 0 }
    }

    public init() {}

    /// Computes physical extents for a single regular file using `F_LOG2PHYS_EXT` (`O_NOFOLLOW`).
    public func physicalExtents(forFileAt path: String) -> [PhysicalExtent] {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0 else {
            return []
        }
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var extents: [PhysicalExtent] = []
        var logicalOffset: off_t = 0
        let fileSize = st.st_size
        var guardIterations = 0

        while logicalOffset < fileSize && guardIterations < 4096 {
            guardIterations += 1
            var info = log2phys(
                l2p_flags: 0,
                l2p_contigbytes: fileSize - logicalOffset,
                l2p_devoffset: logicalOffset
            )
            if fcntl(fd, F_LOG2PHYS_EXT, &info) != 0 {
                break
            }
            let contig = info.l2p_contigbytes
            if contig <= 0 { break }
            if info.l2p_devoffset > 0 {
                extents.append(PhysicalExtent(dev: st.st_dev, offset: info.l2p_devoffset, length: contig))
            }
            logicalOffset += contig
        }
        return extents
    }

    /// Bytes that come back when only this file is deleted: blocks shared with a clone do not count.
    static func privateBytes(_ path: String) -> Int64? {
        var list = attrlist()
        list.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        list.forkattr = UInt32(ATTR_CMNEXT_PRIVATESIZE)
        let size = MemoryLayout<UInt32>.size + MemoryLayout<off_t>.size
        return withUnsafeTemporaryAllocation(byteCount: size, alignment: 4) { buffer in
            guard getattrlist(path, &list, buffer.baseAddress!, size, UInt32(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)) == 0,
                  buffer.loadUnaligned(as: UInt32.self) == UInt32(size) else { return nil }
            return max(0, buffer.loadUnaligned(fromByteOffset: 4, as: off_t.self))
        }
    }

    /// Analyzes a set of file paths and deduplicates APFS clone extents that map to the same physical disk offset.
    public func analyzeFiles(_ paths: [String]) -> CloneAnalysis {
        var seenExtents = Set<PhysicalExtent>()
        var totalAlloc: Int64 = 0
        var uniqueBytes: Int64 = 0
        var inspected = 0

        for path in paths {
            var st = stat()
            guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            inspected += 1
            let alloc = Int64(st.st_blocks) * 512
            totalAlloc += alloc

            let extents = physicalExtents(forFileAt: path)
            if extents.isEmpty {
                uniqueBytes += alloc
            } else {
                for ext in extents {
                    if seenExtents.insert(ext).inserted {
                        uniqueBytes += Int64(ext.length)
                    }
                }
            }
        }

        let clampedUnique = min(totalAlloc, uniqueBytes)
        return CloneAnalysis(
            totalLogicalAllocatedBytes: totalAlloc,
            uniquePhysicalBytes: clampedUnique,
            sharedCloneBytes: max(0, totalAlloc - clampedUnique),
            inspectedFiles: inspected
        )
    }
}
