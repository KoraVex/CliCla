import Foundation
import CliClaCore
import ImageIO
import CryptoKit

enum SimilarScan {
    struct Item: Sendable {
        let url: URL
        let identity: FileIdentity
        let bytes: Int64
        let preview: CGImage?
        let details: String
        let pixels: [UInt8]
        let words: Set<Int>
    }
    struct Pair: Sendable {
        let left: Item
        let right: Item
        let score: Int
    }
    struct Result: Sendable {
        var pairs = [Pair]()
        var files = 0
        var limited = false
        var skipped = 0
    }

    static func run(_ folder: URL, ignore: IgnoreListStore = IgnoreListStore()) throws -> Result {
        let root = folder.standardizedFileURL
        let home = NSHomeDirectory() + "/"
        guard root.path.hasPrefix(home), !root.path.hasPrefix(home + "Library/"),
              root.lastPathComponent != "Library", !root.pathComponents.contains(where: { $0.hasPrefix(".") }),
              root.resolvingSymlinksInPath().path == root.path,
              !root.pathComponents.contains(where: { ["app","photoslibrary","bundle","framework"].contains(($0 as NSString).pathExtension.lowercased()) }),
              let excluded = ignore.validatedPaths(),
              (try root.resourceValues(forKeys: [.volumeIsLocalKey, .isPackageKey])).volumeIsLocal == true,
              (try root.resourceValues(forKeys: [.isPackageKey])).isPackage != true
        else { throw CocoaError(.fileReadNoPermission) }
        var result = Result()
        var pending = [(root,0)]
        var items = [Item]()
        var digests = Set<SHA256.Digest>()
        var visited = 0
        var bytes: Int64 = 0
        var base = stat()
        guard lstat(root.path, &base) == 0 else { throw CocoaError(.fileReadNoPermission) }
        while let (dir,depth) = pending.popLast() {
            try Task.checkCancellation()
            guard dir.resolvingSymlinksInPath().path == dir.path,
                  let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else {
                if depth == 0 { throw CocoaError(.fileReadNoPermission) }
                result.skipped += 1
                continue
            }
            for url in list.sorted(by: { $0.path < $1.path }) {
                try Task.checkCancellation()
                visited += 1
                guard visited <= 20000, result.files < 1200, bytes < 1_500_000_000 else {
                    result.limited = true
                    return result
                }
                var st = stat()
                guard lstat(url.path, &st) == 0, st.st_dev == base.st_dev, st.st_uid == getuid(),
                      st.st_flags & UInt32(SF_DATALESS) == 0 else { result.skipped += 1; continue }
                if st.st_mode & S_IFMT == S_IFDIR {
                    if depth < 8, (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == false,
                       !["Library","node_modules"].contains(url.lastPathComponent),
                       !excluded.contains(where: { url.path.lowercased() == $0.lowercased() || url.path.lowercased().hasPrefix($0.lowercased() + "/") }) {
                        pending.append((url, depth+1))
                    } else { result.skipped += 1 }
                    continue
                }
                let ext = url.pathExtension.lowercased()
                let text = ["txt","md","markdown"].contains(ext)
                guard text || ["jpg","jpeg","png","heic","webp"].contains(ext) else { continue }
                guard st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1, st.st_size > 0,
                      st.st_size <= (text ? 262144 : 24_000_000), !ignore.isIgnored(url.path, ignoredPaths: excluded),
                      let item = autoreleasepool(invoking: { read(url, text, st, &digests) }) else {
                    result.skipped += 1
                    continue
                }
                bytes += item.bytes
                result.files += 1
                guard !item.words.isEmpty || !item.pixels.isEmpty else { continue }
                var best: Pair?
                for other in items {
                    if let score = similarity(item, other), score > (best?.score ?? 0) {
                        best = Pair(left: other, right: item, score: score)
                    }
                }
                if let best {
                    result.pairs.append(best)
                    result.pairs.sort { $0.score > $1.score }
                    if result.pairs.count > 100 { result.pairs.removeLast(); result.limited = true }
                }
                items.append(item)
            }
        }
        return result
    }

    private static func read(_ url: URL, _ text: Bool, _ expected: stat, _ seen: inout Set<SHA256.Digest>) -> Item? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_ino == expected.st_ino, s.st_dev == expected.st_dev,
              s.st_nlink == 1, s.st_size == expected.st_size, s.st_flags & UInt32(SF_DATALESS) == 0,
              let id = FileIdentity(path: url.path),
              let data = try? handle.read(upToCount: Int(s.st_size)+1), data.count == s.st_size,
              FileIdentity(path: url.path) == id else { return nil }
        guard seen.insert(SHA256.hash(data: data)).inserted else {
            return Item(url: url, identity: id, bytes: s.st_size, preview: nil, details: "", pixels: [], words: [])
        }
        if text {
            guard !data.contains(0), let value = String(data: data, encoding: .utf8) else { return nil }
            let tokens = value.lowercased().split { !$0.isLetter && !$0.isNumber }
            guard tokens.count >= 20 else { return nil }
            var shingles = Set<Int>()
            for i in 2..<tokens.count {
                var h = Hasher()
                for word in tokens[i-2...i] { h.combine(word) }
                shingles.insert(h.finalize())
            }
            guard shingles.count >= 10 else { return nil }
            return Item(url: url, identity: id, bytes: s.st_size, preview: nil, details: url.pathExtension.uppercased(),
                        pixels: [], words: Set(shingles.sorted().prefix(512)))
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) as String?, ["public.jpeg","public.png","public.heic","org.webmproject.webp"].contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String:Any],
              let w = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let h = properties[kCGImagePropertyPixelHeight as String] as? Int,
              (32...20000).contains(w), (32...20000).contains(h), w*h <= 60_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 160
              ] as CFDictionary) else { return nil }
        var pixels = [UInt8](repeating: 0, count: 256)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: 8, height: 8, bitsPerComponent: 8,
                bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            return true
        }
        guard drawn else { return nil }
        return Item(url: url, identity: id, bytes: s.st_size, preview: image, details: "\(w) × \(h)", pixels: pixels, words: [])
    }

    private static func similarity(_ a: Item, _ b: Item) -> Int? {
        if let x = a.preview, let y = b.preview {
            let ratio = Double(x.width * y.height) / Double(x.height * y.width)
            guard (0.94...1.06).contains(ratio) else { return nil }
            var delta = 0
            for i in a.pixels.indices {
                delta += abs(Int(a.pixels[i]) - Int(b.pixels[i]))
                if delta > 3600 { return nil }
            }
            return min(99, 100 - delta * 100 / (192 * 255))
        }
        guard !a.words.isEmpty, !b.words.isEmpty else { return nil }
        let common = a.words.intersection(b.words).count
        let score = 100 * common / (a.words.count + b.words.count - common)
        return score >= 78 ? min(score,99) : nil
    }
}
