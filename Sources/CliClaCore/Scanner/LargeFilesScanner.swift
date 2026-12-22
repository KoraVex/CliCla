import Foundation
import Darwin

public enum LargeFileCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case video
    case archive
    case diskImage
    case vmOrModel
    case document
    case audio
    case image
    case database, executable
    case other

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .video: return "film"
        case .archive: return "archivebox"
        case .diskImage: return "opticaldiscdrive"
        case .vmOrModel: return "cpu"
        case .document: return "doc.richtext"
        case .audio: return "waveform"
        case .image: return "photo"
        case .database: return "cylinder"
        case .executable: return "terminal"
        case .other: return "doc"
        }
    }

    public static func classify(fileName: String, executable: Bool = false) -> LargeFileCategory {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "mp4", "mov", "mkv", "avi", "webm", "m4v", "prores", "mts":
            return .video
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst", "apkg", "colpkg":
            return .archive
        case "dmg", "iso", "pkg", "img", "sparseimage", "sparsebundle", "cdr":
            return .diskImage
        case "gguf", "safetensors", "onnx", "pt", "pth", "ckpt", "vmdk", "qcow2", "vdi", "utm", "pvm", "hdd":
            return .vmOrModel
        case "pdf", "psd", "ai", "sketch", "fig", "key", "pptx", "xlsx", "docx", "csv", "parquet":
            return .document
        case "wav", "flac", "aiff", "mp3", "m4a", "aac", "ogg":
            return .audio
        case "raw", "dng", "cr2", "nef", "arw", "tiff", "tif", "png", "jpg", "jpeg", "heic", "webp":
            return .image
        case "db", "sqlite", "sqlite3", "mdb", "db3":
            return .database
        case "bin" where fileName.lowercased().contains(".mlmodelc/"):
            return .vmOrModel
        case "dylib", "so", "exe", "node":
            return .executable
        default:
            return executable ? .executable : .other
        }
    }
}

public struct LargeFileRecord: Identifiable, Codable, Sendable, Hashable {
    public var id: String { path }
    public let scannedIdentity: FileIdentity?
    public let path: String
    public let name: String
    public let allocatedBytes: Int64
    public let lastModified: Date
    public let lastAccessed: Date
    public let category: LargeFileCategory
    public let isICloudFile: Bool

    public var ageDays: Int {
        let reference = max(lastModified, lastAccessed)
        return max(0, Int(Date().timeIntervalSince(reference) / 86_400))
    }

    public init(
        path: String,
        name: String,
        allocatedBytes: Int64,
        lastModified: Date,
        lastAccessed: Date,
        category: LargeFileCategory,
        isICloudFile: Bool = false
    ) {
        self.scannedIdentity = FileIdentity(path: path)
        self.path = path
        self.name = name
        self.allocatedBytes = allocatedBytes
        self.lastModified = lastModified
        self.lastAccessed = lastAccessed
        self.category = category
        self.isICloudFile = isICloudFile
    }
}

/// Fast local-only scanner for Large & Old Files using POSIX `getattrlistbulk` (`O_NOFOLLOW`).
/// Never follows symlinks and skips macOS package libraries (`.photoslibrary`, `.musiclibrary`, `.app`, `.git`, `node_modules`).
/// Results stay 100% local and are never transmitted to Cloud AI.
public final class LargeFilesScanner: Sendable {
    public static let defaultRoots: [String] = [
        "~/Downloads",
        "~/Desktop",
        "~/Documents",
        "~/Movies",
        "~/Music",
        "~/Pictures",
        "~/Library/Mobile Documents/com~apple~CloudDocs"
    ]

    private static let skippedDirectoryNames: Set<String> = [
        ".git",
        "node_modules",
        ".venv",
        "venv",
        ".build",
        "DerivedData",
        "Pods"
    ]

    private static let skippedPackageExtensions: Set<String> = [
        "photoslibrary",
        "musiclibrary",
        "tvlibrary",
        "photolibrary",
        "aplibrary",
        "app",
        "framework",
        "bundle",
        "xcodeproj",
        "xcworkspace",
        "playground"
    ]

    public init() {}

    public func scan(
        roots: [String] = LargeFilesScanner.defaultRoots,
        minBytes: Int64 = 50 * 1024 * 1024,
        maxDepth: Int = 8,
        maxResults: Int = 300,
        token: ScanCancellationToken? = nil
    ) -> [LargeFileRecord] {
        let expandedRoots = roots
            .map { ($0 as NSString).expandingTildeInPath }
            .filter { FileManager.default.fileExists(atPath: $0) }

        final class LockedRecords: @unchecked Sendable {
            private let lock = NSLock()
            var items: [LargeFileRecord] = []
            func append(contentsOf batch: [LargeFileRecord]) {
                lock.lock()
                items.append(contentsOf: batch)
                lock.unlock()
            }
        }
        let collected = LockedRecords()

        DispatchQueue.concurrentPerform(iterations: expandedRoots.count) { idx in
            let local = scanSingleRoot(expandedRoots[idx], minBytes: minBytes, maxDepth: maxDepth, token: token)
            if !local.isEmpty {
                collected.append(contentsOf: local)
            }
        }

        // Deduplicate by path and sort largest first
        var uniqueByPath: [String: LargeFileRecord] = [:]
        for item in collected.items {
            uniqueByPath[item.path] = item
        }
        return Array(uniqueByPath.values.sorted { $0.allocatedBytes > $1.allocatedBytes }.prefix(maxResults))
    }

    /// Frees local disk space for an iCloud Drive file while keeping it safely in iCloud
    /// (identical to Finder's "Remove Download").
    public func evictICloudDownload(path: String) -> (Bool, String) {
        guard SafetyGuard().isPathSafeToMutate(path).safe, FileManager.default.fileExists(atPath: path) else {
            return (false, "Путь защищён или недоступен.")
        }
        let url = URL(fileURLWithPath: path)
        do {
            try FileManager.default.evictUbiquitousItem(at: url)
            return (true, "Локальная копия удалена; файл сохранён в iCloud.")
        } catch {
            return (false, "Не удалось выгрузить из локального кэша iCloud: \(error.localizedDescription)")
        }
    }

    public func buildRemovalFinding(for record: LargeFileRecord) -> Finding {
        Finding(
            path: record.path,
            displayName: record.name,
            category: "Крупные и старые файлы",
            estimatedBytes: record.allocatedBytes,
            risk: .review,
            source: .userChoice,
            explanation: "Крупный файл (\(record.category.rawValue)), не открывали \(record.ageDays) дн.",
            consequence: "Будет перенесён в Корзину (можно восстановить).",
            action: .moveToTrash,
            isSelected: false
        ).matchingSnapshot(record.scannedIdentity)
    }

    private func scanSingleRoot(_ rootPath: String, minBytes: Int64, maxDepth: Int, token: ScanCancellationToken?) -> [LargeFileRecord] {
        var results: [LargeFileRecord] = []
        var stack: [(String, Int)] = [(rootPath, 0)]

        let bufferSize = 64 * 1024
        let rawBuffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
        defer { rawBuffer.deallocate() }

        var attrList = attrlist()
        attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrList.commonattr =
            UInt32(ATTR_CMN_RETURNED_ATTRS) |
            UInt32(ATTR_CMN_NAME) |
            UInt32(ATTR_CMN_OBJTYPE) |
            UInt32(ATTR_CMN_MODTIME) |
            UInt32(ATTR_CMN_ACCTIME)
        attrList.fileattr = UInt32(ATTR_FILE_ALLOCSIZE)

        while let (currentDir, depth) = stack.popLast() {
            if token?.isCancelled == true { return [] }
            let fd = open(currentDir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            if fd < 0 { continue }
            defer { close(fd) }

            while true {
                let count = getattrlistbulk(fd, &attrList, rawBuffer, bufferSize, 0)
                if count <= 0 { break }

                var cursor = rawBuffer
                for _ in 0..<Int(count) {
                    let entryLength = cursor.loadUnaligned(as: UInt32.self)
                    var field = cursor.advanced(by: MemoryLayout<UInt32>.size)

                    let returned = field.loadUnaligned(as: attribute_set_t.self)
                    field = field.advanced(by: MemoryLayout<attribute_set_t>.size)

                    var name = ""
                    if (returned.commonattr & UInt32(ATTR_CMN_NAME)) != 0 {
                        let ref = field.loadUnaligned(as: attrreference_t.self)
                        let namePtr = field.advanced(by: Int(ref.attr_dataoffset))
                            .assumingMemoryBound(to: CChar.self)
                        name = String(cString: namePtr)
                        field = field.advanced(by: MemoryLayout<attrreference_t>.size)
                    }

                    var objType: UInt32 = 0
                    if (returned.commonattr & UInt32(ATTR_CMN_OBJTYPE)) != 0 {
                        objType = field.loadUnaligned(as: UInt32.self)
                        field = field.advanced(by: MemoryLayout<UInt32>.size)
                    }

                    var modDate = Date.distantPast
                    if (returned.commonattr & UInt32(ATTR_CMN_MODTIME)) != 0 {
                        let ts = field.loadUnaligned(as: timespec.self)
                        modDate = Date(timeIntervalSince1970: TimeInterval(ts.tv_sec))
                        field = field.advanced(by: MemoryLayout<timespec>.size)
                    }

                    var accDate = modDate
                    if (returned.commonattr & UInt32(ATTR_CMN_ACCTIME)) != 0 {
                        let ts = field.loadUnaligned(as: timespec.self)
                        accDate = Date(timeIntervalSince1970: TimeInterval(ts.tv_sec))
                        field = field.advanced(by: MemoryLayout<timespec>.size)
                    }

                    var allocSize: Int64 = 0
                    if (returned.fileattr & UInt32(ATTR_FILE_ALLOCSIZE)) != 0 {
                        allocSize = field.loadUnaligned(as: Int64.self)
                    }

                    if !name.isEmpty {
                        let fullPath = (currentDir as NSString).appendingPathComponent(name)
                        if objType == UInt32(VDIR.rawValue) {
                            if depth < maxDepth && !shouldSkipDirectory(name: name) && !ModelStore.holdsBlobs(fullPath) {
                                stack.append((fullPath, depth + 1))
                            }
                        } else if objType == UInt32(VREG.rawValue), allocSize >= minBytes {
                            let isCloud = fullPath.contains("/Library/Mobile Documents/")
                            results.append(
                                LargeFileRecord(
                                    path: fullPath,
                                    name: name,
                                    allocatedBytes: allocSize,
                                    lastModified: modDate,
                                    lastAccessed: accDate,
                                    category: LargeFileCategory.classify(fileName: fullPath, executable: access(fullPath, X_OK) == 0),
                                    isICloudFile: isCloud
                                )
                            )
                        }
                    }

                    cursor = cursor.advanced(by: Int(entryLength))
                }
            }
        }

        return results
    }

    private func shouldSkipDirectory(name: String) -> Bool {
        if Self.skippedDirectoryNames.contains(name) { return true }
        let ext = (name as NSString).pathExtension.lowercased()
        if !ext.isEmpty && Self.skippedPackageExtensions.contains(ext) { return true }
        return false
    }
}
