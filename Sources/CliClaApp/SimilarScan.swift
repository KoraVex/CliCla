import Foundation
import CliClaCore
import CoreText
import ImageIO
import CryptoKit
import Vision
import Accelerate

/// Finds near-identical photos and text versions inside one chosen folder. Never leaves the Mac.
/// Photos pass two stages. Cheap summaries propose pairs: Vision features (what is shown) and
/// a perceptual hash (how it is laid out). Then `verify` reopens both files and compares them
/// part by part, including the text in them: one number is a tiny share of a screenshot.
enum SimilarScan {
    enum Kind: Sendable { case photo, text }

    struct Item: Sendable, Identifiable {
        var id: String { url.path }
        let url: URL
        let identity: FileIdentity
        let kind: Kind
        let bytes: Int64
        let modified: Date
        let width: Int
        let height: Int
        fileprivate let look: Look
        fileprivate let features: [Float]
        fileprivate let words: [UInt64]
        var pixels: Int { width * height }
    }

    struct Group: Sendable, Identifiable {
        var id: String { items[0].id }
        /// The first item is the suggested one to keep.
        var items: [Item]
        /// Lowest match against the suggested item.
        let score: Int
        /// Files that show exactly what the suggested one shows. Only these may be selected in bulk.
        var copies: Set<String> = []
        var kind: Kind { items[0].kind }
        var extraBytes: Int64 { items.dropFirst().reduce(0) { $0 + $1.bytes } }
    }

    struct Result: Sendable {
        var groups = [Group]()
        var files = 0
        var limited = false
        var skipped = 0
    }

    enum Stage: Sendable { case reading, verifying }

    static let maxFiles = 10_000
    private static let photoTypes: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff"]
    private static let textTypes: Set<String> = ["txt", "md", "markdown"]

    static func run(_ folder: URL, ignore: IgnoreListStore = IgnoreListStore(),
                    progress: @escaping @Sendable (Stage, Int, Int) -> Void = { _, _, _ in }) async throws -> Result {
        var result = Result()
        let (items, twins) = try await load(folder, ignore, &result) { progress(.reading, $0, $1) }
        result.groups = joined(try await checked(items) { progress(.verifying, $0, $1) }, items, twins)
        return result
    }

    static func items(_ folder: URL) async throws -> [Item] {
        var result = Result()
        return try await load(folder, IgnoreListStore(), &result) { _, _ in }.items
    }

    private static func load(_ folder: URL, _ ignore: IgnoreListStore, _ result: inout Result,
                             _ progress: @Sendable (Int, Int) -> Void) async throws -> (items: [Item], twins: [String: [Item]]) {
        let files = try inventory(folder, ignore: ignore, result: &result)
        progress(0, files.count)

        // Bounded: at most `width` decoded files stay in memory.
        let width = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2))
        var found = [(Item, SHA256.Digest)]()
        try await withThrowingTaskGroup(of: (Item, SHA256.Digest)?.self) { group in
            var queue = files[...]
            var done = 0
            func submit() {
                guard let file = queue.popFirst() else { return }
                group.addTask(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return await offload { read(file) }
                }
            }
            for _ in 0..<width { submit() }
            while let value = try await group.next() {
                try Task.checkCancellation()
                done += 1
                if let value { found.append(value) } else { result.skipped += 1 }
                if done % 10 == 0 || done == files.count { progress(done, files.count) }
                submit()
            }
        }
        result.files = found.count
        // Byte-identical files need no comparison: one of them stands for all, the rest return in `joined`.
        var same = [SHA256.Digest: [Item]]()
        for (item, digest) in found { same[digest, default: []].append(item) }
        var items = [Item](), twins = [String: [Item]]()
        for set in same.values {
            let set = set.sorted(by: better)
            items.append(set[0])
            if set.count > 1 { twins[set[0].id] = Array(set.dropFirst()) }
        }
        return (items.sorted { $0.url.path < $1.url.path }, twins)
    }

    /// Puts byte-identical files next to the one that was compared for them.
    private static func joined(_ groups: [Group], _ items: [Item], _ twins: [String: [Item]]) -> [Group] {
        guard !twins.isEmpty else { return groups }
        var placed = Set<String>()
        var out = groups.map { group -> Group in
            var group = group
            group.items = group.items.flatMap { item -> [Item] in
                placed.insert(item.id)
                let same = twins[item.id] ?? []
                // Equal bytes repeat the verdict of their file. For the suggested file they are copies by definition.
                if item.id == group.items[0].id || group.copies.contains(item.id) { group.copies.formUnion(same.map(\.id)) }
                return [item] + same
            }
            return group
        }
        for item in items where !placed.contains(item.id) {
            guard let same = twins[item.id] else { continue }
            out.append(Group(items: [item] + same, score: 100, copies: Set(same.map(\.id))))
        }
        return out.sorted { $0.extraBytes == $1.extraBytes ? $0.id < $1.id : $0.extraBytes > $1.extraBytes }
    }

    /// Vision blocks its thread while it waits for its own work. On Swift's shared threads
    /// several such calls wait for each other forever, so they get a separate limited queue.
    private static let vision: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2))
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static func offload<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in
            vision.addOperation { done.resume(returning: autoreleasepool(invoking: work)) }
        }
    }

    // MARK: - Inventory

    private struct File: Sendable { let url: URL; let info: stat; let kind: Kind }

    private static func inventory(_ folder: URL, ignore: IgnoreListStore, result: inout Result) throws -> [File] {
        let root = folder.standardizedFileURL
        let home = NSHomeDirectory() + "/"
        guard root.path.hasPrefix(home), !root.path.hasPrefix(home + "Library/"),
              root.lastPathComponent != "Library", !root.pathComponents.contains(where: { $0.hasPrefix(".") }),
              root.resolvingSymlinksInPath().path == root.path,
              !root.pathComponents.contains(where: { ["app","photoslibrary","bundle","framework"].contains(($0 as NSString).pathExtension.lowercased()) }),
              let excluded = ignore.validatedPaths(),
              (try root.resourceValues(forKeys: [.volumeIsLocalKey])).volumeIsLocal == true,
              (try root.resourceValues(forKeys: [.isPackageKey])).isPackage != true
        else { throw CocoaError(.fileReadNoPermission) }
        var base = stat()
        guard lstat(root.path, &base) == 0 else { throw CocoaError(.fileReadNoPermission) }
        let hidden = excluded.map { $0.lowercased() }
        var files = [File]()
        var pending = [(root, 0)]
        var visited = 0
        while let (dir, depth) = pending.popLast() {
            try Task.checkCancellation()
            guard dir.resolvingSymlinksInPath().path == dir.path,
                  let list = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else {
                if depth == 0 { throw CocoaError(.fileReadNoPermission) }
                result.skipped += 1
                continue
            }
            for url in list.sorted(by: { $0.path < $1.path }) {
                visited += 1
                guard visited <= 200_000, files.count < maxFiles else { result.limited = true; return files }
                var st = stat()
                guard lstat(url.path, &st) == 0, st.st_dev == base.st_dev, st.st_uid == getuid(),
                      st.st_flags & UInt32(SF_DATALESS) == 0 else { result.skipped += 1; continue }
                if st.st_mode & S_IFMT == S_IFDIR {
                    let path = url.path.lowercased()
                    if depth < 12, (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == false,
                       !["Library", "node_modules"].contains(url.lastPathComponent),
                       !hidden.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                        pending.append((url, depth + 1))
                    } else { result.skipped += 1 }
                    continue
                }
                let ext = url.pathExtension.lowercased()
                let kind: Kind
                if photoTypes.contains(ext) { kind = .photo } else if textTypes.contains(ext) { kind = .text } else { continue }
                guard st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1, st.st_size > 0,
                      st.st_size <= (kind == .text ? 1_048_576 : 80_000_000),
                      !ignore.isIgnored(url.path, ignoredPaths: excluded) else { result.skipped += 1; continue }
                files.append(File(url: url, info: st, kind: kind))
            }
        }
        return files
    }

    // MARK: - Reading

    private static func read(_ file: File) -> (Item, SHA256.Digest)? {
        let path = file.url.path
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_ino == file.info.st_ino, s.st_dev == file.info.st_dev,
              s.st_nlink == 1, s.st_size == file.info.st_size, s.st_flags & UInt32(SF_DATALESS) == 0,
              let id = FileIdentity(path: path),
              let data = try? handle.read(upToCount: Int(s.st_size) + 1), data.count == s.st_size,
              FileIdentity(path: path) == id else { return nil }
        let digest = SHA256.hash(data: data)
        func item(width: Int = 0, height: Int = 0, look: Look = Look(),
                  features: [Float] = [], words: [UInt64] = []) -> (Item, SHA256.Digest) {
            (Item(url: file.url, identity: id, kind: file.kind, bytes: Int64(s.st_size),
                  modified: Date(timeIntervalSince1970: TimeInterval(s.st_mtimespec.tv_sec)),
                  width: width, height: height, look: look,
                  features: features, words: words), digest)
        }
        if file.kind == .text { return sketch(data).map { item(words: $0) } }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) >= 1,
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let w = p[kCGImagePropertyPixelWidth as String] as? Int,
              let h = p[kCGImagePropertyPixelHeight as String] as? Int,
              (64...30000).contains(w), (64...30000).contains(h), w * h <= 200_000_000,
              let image = thumbnail(source, 1024), var look = perceptual(image), let seen = vision(image) else { return nil }
        look.exact = look.exact || seen.document
        look.text = seen.text
        return item(width: w, height: h, look: look, features: seen.features)
    }

    static func thumbnail(_ source: CGImageSource, _ size: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size
        ] as CFDictionary)
    }

    /// Pages photographed on one desk look the same to feature prints, yet each page is unique.
    private static func vision(_ image: CGImage) -> (features: [Float], document: Bool, text: Bool)? {
        let look = VNGenerateImageFeaturePrintRequest()
        look.imageCropAndScaleOption = .scaleFill
        let text = VNDetectTextRectanglesRequest()
        let labels = VNClassifyImageRequest()
        guard (try? VNImageRequestHandler(cgImage: image).perform([look, text, labels])) != nil,
              let print = look.results?.first, print.elementType == .float else { return nil }
        let named = (labels.results ?? []).contains { $0.confidence >= 0.3 && pageLabels.contains($0.identifier) }
        return (print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) },
                named || (text.results?.count ?? 0) >= 8, !(text.results ?? []).isEmpty)
    }

    private static let pageLabels: Set<String> = ["document", "printed_page", "receipt", "screenshot", "chart", "diagram",
                                                  "map", "sheet_music", "newspaper", "handwriting", "book", "whiteboard", "blackboard"]

    /// Small layout and color summaries of one image.
    struct Look: Sendable {
        fileprivate var hash: UInt64 = 0
        /// Luminance contrast. Blank pages and flat backgrounds have no layout to compare.
        fileprivate var spread: Float = 0
        /// 16×16 and 48×48 luminance maps, zero mean, unit length: their product is a correlation.
        fileprivate var coarse: [Float] = []
        fileprivate var fine: [Float] = []
        /// 32×32 luminance without lighting: a soft shadow must not outweigh what is drawn on the page.
        fileprivate var detail: [Float] = []
        /// 64×64 luminance: one value for each part that `gap` compares.
        fileprivate var parts: [UInt8] = []
        /// 4×4 RGB. Tells apart color variants of one composition.
        fileprivate var colors: [Float] = []
        /// Screenshots, scans and photographed pages. Small details carry the content, so matching is strict.
        fileprivate var exact = false
        fileprivate var text = false
    }

    private static func perceptual(_ image: CGImage) -> Look? {
        func render(_ image: CGImage, _ w: Int, _ h: Int, color: Bool = false) -> [UInt8]? {
            let depth = color ? 4 : 1
            var out = [UInt8](repeating: 0, count: w * h * depth)
            let ok = out.withUnsafeMutableBytes { raw -> Bool in
                guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * depth,
                    space: color ? CGColorSpaceCreateDeviceRGB() : CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: color ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.none.rawValue) else { return false }
                c.setFillColor(gray: 1, alpha: 1)
                c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                c.interpolationQuality = .high
                c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            return ok ? out : nil
        }
        func normalized(_ map: [UInt8]) -> (values: [Float], spread: Float) {
            let mean = map.reduce(Float(0)) { $0 + Float($1) } / Float(map.count)
            let shifted = map.map { Float($0) - mean }
            let length = vDSP.sumOfSquares(shifted).squareRoot()
            return (length > 0 ? vDSP.divide(shifted, length) : shifted, length / Float(map.count).squareRoot())
        }
        // One reduction of the large picture. Every small map is made from its result.
        guard let canvas = CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        canvas.interpolationQuality = .high
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: 256, height: 256))
        guard let base = canvas.makeImage(), let small = render(base, 9, 8), let coarse = render(base, 16, 16),
              let fine = render(base, 48, 48), let middle = render(base, 32, 32), let colors = render(base, 4, 4, color: true), let parts = render(base, 64, 64),
              let full = render(image, max(1, image.width / 2), max(1, image.height / 2)) else { return nil }
        var look = Look()
        for y in 0..<8 { for x in 0..<8 where small[y * 9 + x] > small[y * 9 + x + 1] { look.hash |= 1 << UInt64(y * 8 + x) } }
        (look.coarse, look.spread) = normalized(coarse)
        look.fine = normalized(fine).values
        look.detail = highPass(middle)
        look.parts = parts
        look.colors = colors.enumerated().filter { $0.offset % 4 != 3 }.map { Float($0.element) }
        var shades = [Int](repeating: 0, count: 256)
        full.withUnsafeBufferPointer { for value in $0 { shades[Int(value)] += 1 } }
        var peak = 0
        for i in 1..<255 { peak = max(peak, shades[i - 1] + shades[i] + shades[i + 1]) }
        look.exact = peak * 100 > full.count * 35
        // Almost colorless pictures are usually paper, even when no text was recognized.
        // Plain loops: older compilers give up on the same sum written as one expression.
        var chroma: Float = 0
        for i in stride(from: 0, to: look.colors.count, by: 3) {
            let r = look.colors[i], g = look.colors[i + 1], b = look.colors[i + 2]
            let high: Float = max(r, g, b), low: Float = min(r, g, b)
            chroma += high - low
        }
        chroma /= 16
        look.exact = look.exact || chroma < 14
        return look
    }

    private static func highPass(_ map: [UInt8], side: Int = 32) -> [Float] {
        var out = [Float](repeating: 0, count: map.count)
        for y in 0..<side { for x in 0..<side {
            var sum: Float = 0, count: Float = 0
            for v in max(0, y - 3)...min(side - 1, y + 3) { for u in max(0, x - 3)...min(side - 1, x + 3) {
                sum += Float(map[v * side + u]); count += 1
            } }
            out[y * side + x] = Float(map[y * side + x]) - sum / count
        } }
        return out
    }

    static func detail(_ a: Item, _ b: Item) -> Float { detail(a.look.detail, b.look.detail) }

    /// Best correlation of details within a small shift of the frame.
    private static func detail(_ a: [Float], _ b: [Float], side: Int = 32) -> Float {
        var best: Float = -1
        for dy in -2...2 { for dx in -2...2 {
            var ab: Float = 0, aa: Float = 0, bb: Float = 0
            for y in max(0, dy)..<min(side, side + dy) { for x in max(0, dx)..<min(side, side + dx) {
                let p = a[y * side + x], q = b[(y - dy) * side + x - dx]
                ab += p * q; aa += p * p; bb += q * q
            } }
            if aa > 0, bb > 0 { best = max(best, ab / (aa * bb).squareRoot()) }
        } }
        return best
    }

    /// Bottom-k sketch of three-word phrases. The hash is stable, so results repeat between launches.
    private static func sketch(_ data: Data) -> [UInt64]? {
        guard !data.contains(0), let value = String(data: data, encoding: .utf8) else { return nil }
        let tokens = value.lowercased().split { !$0.isLetter && !$0.isNumber }
        guard tokens.count >= 20 else { return nil }
        var phrases = Set<UInt64>()
        for i in 2..<tokens.count {
            var h: UInt64 = 0xcbf29ce484222325
            for word in tokens[i-2...i] {
                for byte in word.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
                h = (h ^ 0xff) &* 0x100000001b3
            }
            phrases.insert(h ^ (h >> 31))
        }
        guard phrases.count >= 10 else { return nil }
        return Array(phrases.sorted().prefix(512))
    }

    // MARK: - Matching

    static func similarity(_ a: Item, _ b: Item) -> Int? {
        guard a.kind == b.kind else { return nil }
        if a.kind == .text {
            // Unbiased Jaccard estimate: the smallest k values of the union present in both sketches.
            var i = 0, j = 0, seen = 0, common = 0
            while seen < 512, i < a.words.count || j < b.words.count {
                seen += 1
                if j == b.words.count || (i < a.words.count && a.words[i] < b.words[j]) { i += 1 }
                else if i == a.words.count || b.words[j] < a.words[i] { j += 1 }
                else { common += 1; i += 1; j += 1 }
            }
            let score = 100 * common / max(1, seen)
            return score >= 60 ? min(99, score) : nil
        }
        let ratio = Double(a.width * b.height) / Double(a.height * b.width)
        // A rotated copy keeps its raw pixel sides, so accept the inverse as well.
        let turned = Double(a.width * b.width) / Double(a.height * b.height)
        guard (0.9...1.11).contains(ratio) || (0.9...1.11).contains(turned) else { return nil }
        guard a.features.count == b.features.count, min(a.look.spread, b.look.spread) >= 1 else { return nil }
        let bits = (a.look.hash ^ b.look.hash).nonzeroBitCount
        guard bits <= 22 else { return nil }
        let m = metrics(a, b)
        guard m.color <= 18 else { return nil }
        let match: Bool
        if m.fine >= 0.99 && m.color <= 6 && bits <= 4 && m.seen <= 0.7 {
            // Heavy recompression changes texture for Vision, but the structure stays identical.
            match = true
        } else if a.look.exact || b.look.exact {
            // Pages of one document look alike to Vision. Only the position of lines tells them apart.
            match = m.fine >= 0.98 && m.seen <= 0.4 && m.color <= 8 && !clearlyDifferent(a.look.parts, b.look.parts)
        } else {
            match = (m.seen <= 0.35 && m.coarse >= 0.75) || (m.seen <= 0.55 && m.coarse >= 0.83 && bits <= 10)
        }
        // The costly check runs only for pairs that passed everything else.
        return match && detail(a, b) >= 0.55 ? max(50, min(99, Int((100 - m.seen * 60 - (1 - m.coarse) * 60).rounded()))) : nil
    }

    /// A changed result or line is visible here already, so most different screens are never reopened.
    /// A shift of one part is forgiven; what remains is judged by `verify`.
    private static func clearlyDifferent(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { b in
            for y in 0..<64 { for x in 0..<64 where abs(Int(a[y * 64 + x]) - Int(b[y * 64 + x])) > 28 {
                var best = 255
                for v in max(0, y - 1)...min(63, y + 1) { for u in max(0, x - 1)...min(63, x + 1) {
                    best = min(best, abs(Int(a[y * 64 + x]) - Int(b[v * 64 + u])))
                } }
                if best > 28 { return true }
            } }
            return false
        } }
    }

    struct Metrics { let bits: Int; let seen, coarse, fine, color: Float }

    static func metrics(_ a: Item, _ b: Item) -> Metrics {
        Metrics(bits: (a.look.hash ^ b.look.hash).nonzeroBitCount,
                seen: vDSP.distanceSquared(a.features, b.features).squareRoot(),
                coarse: vDSP.dot(a.look.coarse, b.look.coarse), fine: vDSP.dot(a.look.fine, b.look.fine),
                color: vDSP.sum(vDSP.absolute(vDSP.subtract(a.look.colors, b.look.colors))) / 48)
    }

    static func isGraphic(_ item: Item) -> Bool { item.look.exact }

    /// Every member must match the suggested item directly. Chains (A≈B≈C, A≉C) are never merged.
    /// `verdict` is nil for a pair that has not been verified yet; it then counts as a match.
    static func grouped(_ items: [Item], verdict: (Item, Item) -> Verdict? = { _, _ in nil }) throws -> [Group] {
        let ranked = items.sorted(by: better)
        var leaders = [(item: Item, members: [(item: Item, score: Int, copy: Bool)])]()
        for (index, item) in ranked.enumerated() {
            if index % 64 == 0 { try Task.checkCancellation() }
            var near = [(index: Int, score: Int)]()
            for i in leaders.indices {
                if let score = similarity(leaders[i].item, item) { near.append((i, score)) }
            }
            near.sort { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }
            var best: (index: Int, score: Int, copy: Bool)?
            // A real copy is among the closest ones. Without the limit, folders of similar screens never finish.
            for candidate in near.prefix(4) {
                let checked = verdict(leaders[candidate.index].item, item)
                if checked == .different { continue }
                best = (candidate.index, candidate.score, checked == .copy)
                break
            }
            if let best { leaders[best.index].members.append((item, best.score, best.copy)) } else { leaders.append((item, [])) }
        }
        return leaders.filter { !$0.members.isEmpty }.map { leader in
            Group(items: [leader.item] + leader.members.sorted { $0.score > $1.score }.map(\.item),
                  score: leader.members.map(\.score).min() ?? 0,
                  copies: Set(leader.members.filter(\.copy).map(\.item.id)))
        }.sorted { $0.extraBytes == $1.extraBytes ? $0.id < $1.id : $0.extraBytes > $1.extraBytes }
    }

    // MARK: - Verification

    enum Verdict: Sendable { case copy, similar, different }
    private struct Pair: Hashable { let a: String, b: String }

    /// Groups, verifies the proposed pairs and regroups until every shown pair has been verified.
    private static func checked(_ items: [Item], _ progress: @Sendable (Int, Int) -> Void) async throws -> [Group] {
        var known = [Pair: Verdict]()
        var round = 0
        while true {
            round += 1
            // The last round drops what is still unverified: hiding a pair is safe, showing it is not.
            let table = known, last = round > 6
            let groups = try grouped(items) { table[Pair(a: $0.id, b: $1.id)] ?? ($0.kind == .photo && last ? .different : nil) }
            let open = groups.filter { $0.kind == .photo }.flatMap { group in
                group.items.dropFirst().filter { table[Pair(a: group.id, b: $0.id)] == nil }.map { (group.items[0], $0) }
            }
            if open.isEmpty { return groups }
            let total = known.count + open.count
            if round == 1 {
                // Zero of zero: waiting for macOS, nothing to count yet.
                progress(0, 0)
                try await reader.prepare()
            }
            progress(known.count, total)
            try await withThrowingTaskGroup(of: (Pair, Verdict).self) { tasks in
                var queue = open[...]
                func submit() {
                    guard let (a, b) = queue.popFirst() else { return }
                    tasks.addTask(priority: .userInitiated) {
                        try Task.checkCancellation()
                        return (Pair(a: a.id, b: b.id), await offload { verify(a, b) })
                    }
                }
                for _ in 0..<8 { submit() }
                while let (pair, verdict) = try await tasks.next() { 
                    known[pair] = verdict
                    progress(known.count, total)
                    submit()
                }
            }
        }
    }

    /// `copy` needs two independent proofs: no part stands out and the recognized characters are equal.
    /// Heavy compression can hide one changed letter from either check alone, so doubt means `similar`.
    static func verify(_ a: Item, _ b: Item) -> Verdict {
        let side = min(2048, max(a.width, a.height), max(b.width, b.height))
        guard let p = view(a, side), let q = view(b, side) else { return .different }
        let gap = gap(p.pixels, q.pixels)
        // A white drawing on a transparent picture is invisible on white. Equal on white and on black means equal.
        let onBlack = p.dark != nil && q.dark != nil ? Self.gap(p.dark!, q.dark!) : gap
        // On a screen or a page any visible difference is a different content.
        let strict = a.look.exact || b.look.exact
        if strict && (gap.clear || onBlack.clear) { return .different }
        // Without its transparency a picture is not the same file any more.
        if (p.dark == nil) != (q.dark == nil) { return .similar }
        let clean = gap.clean && onBlack.clean
        if !clean && !a.look.text && !b.look.text { return .similar }
        guard let left = p.words(), let right = q.words() else { return .similar }
        if clean && characters(left) == characters(right) { return .copy }
        return strict || agree(left, right) ? .similar : .different
    }

    /// Characters without order or spacing: recognition splits lines unevenly, yet reads the same signs.
    private static func characters(_ words: [String: Int]) -> [Character: Int] {
        words.reduce(into: [:]) { out, word in for sign in word.key { out[sign, default: 0] += word.value } }
    }

    /// For threshold tuning.
    static func measure(_ a: Item, _ b: Item) -> Gap? {
        let side = min(2048, max(a.width, a.height), max(b.width, b.height))
        guard let p = view(a, side), let q = view(b, side) else { return nil }
        return gap(p.pixels, q.pixels)
    }

    /// One opened picture. A series compares the same file with many others, so a few stay in memory.
    private final class View: @unchecked Sendable {
        let pixels: [UInt8]
        /// The same on black, only for a picture with transparent parts.
        let dark: [UInt8]?
        private let image: CGImage
        private let lock = NSLock()
        private var text: [String: Int]?

        init(image: CGImage, pixels: [UInt8], dark: [UInt8]?) { self.image = image; self.pixels = pixels; self.dark = dark }

        func words() -> [String: Int]? {
            lock.withLock {
                if text == nil { text = SimilarScan.words(image) }
                return text
            }
        }
    }

    nonisolated(unsafe) private static let views: NSCache<NSString, View> = {
        let cache = NSCache<NSString, View>()
        cache.totalCostLimit = 300_000_000
        return cache
    }()

    /// Both pictures are reduced to the size of the smaller one, so a compressed copy is judged fairly.
    private static func view(_ item: Item, _ side: Int) -> View? {
        guard FileIdentity(path: item.id) == item.identity else { return nil }
        let key = "\(side)|\(item.identity)|\(item.id)" as NSString
        if let known = views.object(forKey: key) { return known }
        guard let image = picture(item, side), let pixels = pixels(image, 1024) else { return nil }
        let opaque: Set<CGImageAlphaInfo> = [.none, .noneSkipFirst, .noneSkipLast]
        let black = opaque.contains(image.alphaInfo) ? nil : Self.pixels(image, 1024, background: 0)
        let view = View(image: image, pixels: pixels, dark: black == pixels ? nil : black)
        views.setObject(view, forKey: key, cost: pixels.count + (view.dark?.count ?? 0) + image.bytesPerRow * image.height)
        return view
    }

    private static func picture(_ item: Item, _ side: Int) -> CGImage? {
        CGImageSourceCreateWithURL(item.url as CFURL, nil).flatMap { thumbnail($0, side) }
    }

    /// How far apart the parts of two pictures are, 0…255, in brightness or color.
    /// An average over the whole picture hides a changed number; the worst part shows it.
    struct Gap: Sendable {
        /// The worst of 64×64 parts.
        let worst: Float
        /// The 12th worst: compression touches many parts alike, an edit stands out from this level.
        let noise: Float
        /// Nothing stands out: a compressed or resized copy.
        var clean: Bool { worst <= 12 && worst <= max(1, noise * 2.2) }
        /// Too large for compression alone.
        var clear: Bool { worst > 20 || worst > max(3, noise * 2.6) }
    }

    /// A shift of one pixel is forgiven.
    static func gap(_ p: [UInt8], _ q: [UInt8]) -> Gap {
        let side = 1024, cell = 16, row = side * 4, size = cell * cell
        var parts = [Float]()
        parts.reserveCapacity(4096)
        let shifts = [(0, 0), (1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)]
        p.withUnsafeBufferPointer { p in q.withUnsafeBufferPointer { q in
            for top in stride(from: 0, to: side, by: cell) { for left in stride(from: 0, to: side, by: cell) {
                if parts.last ?? 0 > 20 { return }
                var best = Int.max
                for (dx, dy) in shifts where best > size {
                    var red = 0, green = 0, blue = 0, light = 0
                    // Signed sums of 4×4 blocks: compression noise cancels itself out, a changed stroke does not.
                    for blockY in stride(from: top, to: top + cell, by: 4) { for blockX in stride(from: left, to: left + cell, by: 4) {
                        var r = 0, g = 0, b = 0
                        for y in blockY..<blockY + 4 {
                            let from = y * row, to = min(side - 1, max(0, y + dy)) * row
                            for x in blockX..<blockX + 4 {
                                let i = from + x * 4, j = to + min(side - 1, max(0, x + dx)) * 4
                                r += Int(p[i]) - Int(q[j]); g += Int(p[i + 1]) - Int(q[j + 1]); b += Int(p[i + 2]) - Int(q[j + 2])
                            }
                        }
                        red += abs(r); green += abs(g); blue += abs(b)
                        light += abs(77 * r + 150 * g + 29 * b) >> 8
                    } }
                    // JPEG blurs color more than brightness, so color counts for half.
                    best = min(best, max(light, max(red, green, blue) / 2))
                }
                parts.append(Float(best) / Float(cell * cell))
            } }
        } }
        // An obvious difference ends the comparison early.
        if let last = parts.last, last > 20 { return Gap(worst: last, noise: 0) }
        parts.sort(by: >)
        return Gap(worst: parts[0], noise: parts[11])
    }

    private static func pixels(_ image: CGImage, _ side: Int, background: CGFloat = 1) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: side * side * 4)
        let ok = out.withUnsafeMutableBytes { raw -> Bool in
            guard let c = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.setFillColor(gray: background, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: side, height: side))
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return ok ? out : nil
    }

    /// macOS prepares the text model once per app build, which can take a minute. Pictures compared meanwhile
    /// would count as unread and real copies would lose their mark, so the comparison waits for the model first.
    private final class Reader: @unchecked Sendable {
        private enum State { case idle, preparing, ready }
        private let lock = NSLock()
        private var state = State.idle
        private var stuck = 0
        private let queue = DispatchQueue(label: "CliCla.text", qos: .userInitiated, attributes: .concurrent)

        /// Returns early when macOS never finishes. Text then stays unread, and unread text means a manual check.
        func prepare() async throws {
            let first = lock.withLock { () -> Bool in
                guard state == .idle else { return false }
                state = .preparing
                return true
            }
            if first {
                queue.async { [self] in
                    // The recognition part loads only when there is something to read.
                    let request = SimilarScan.textRequest()
                    if let image = Self.sample() { try? VNImageRequestHandler(cgImage: image).perform([request]) }
                    lock.withLock { state = .ready }
                }
            }
            let deadline = ContinuousClock.now + .seconds(180)
            while lock.withLock({ state != .ready }), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
        }

        private static func sample() -> CGImage? {
            guard let c = CGContext(data: nil, width: 480, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            c.setFillColor(gray: 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: 480, height: 120))
            c.textPosition = CGPoint(x: 30, y: 40)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Текст 123 Text", attributes: [
                .font: CTFontCreateWithName("Helvetica" as CFString, 48, nil)])), c)
            return c.makeImage()
        }

        func perform(_ request: VNRecognizeTextRequest, on image: CGImage) -> Bool {
            // A few pictures that never finish must not pile up threads. One slow picture spoils only its own pair.
            guard lock.withLock({ state != .preparing && stuck < 8 }) else { return false }
            let done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) let request = request
            nonisolated(unsafe) var ok = false, finished = false, abandoned = false
            queue.async { [self] in
                let read = (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil
                lock.withLock {
                    ok = read
                    finished = true
                    if abandoned { stuck -= 1 }
                }
                done.signal()
            }
            _ = done.wait(timeout: .now() + 30)
            return lock.withLock {
                if !finished { abandoned = true; stuck += 1 }
                return finished && ok
            }
        }
    }
    private static let reader = Reader()

    private static func textRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["ru-RU", "en-US"]
        return request
    }

    /// Words and numbers recognized on this Mac.
    static func words(_ image: CGImage) -> [String: Int]? {
        let request = textRequest()
        guard reader.perform(request, on: image) else { return nil }
        var out = [String: Int]()
        for line in request.results ?? [] {
            guard let text = line.topCandidates(1).first, text.confidence >= 0.3 else { continue }
            let plain = text.string.lowercased().map { "–—−".contains($0) ? "-" : $0 }
            for token in plain.split(whereSeparator: { !$0.isLetter && !$0.isNumber && !"+-%".contains($0) }) {
                out[String(token), default: 0] += 1
            }
        }
        return out
    }

    /// Separate shots of one scene: distant signs are read unevenly, so only a clear conflict counts.
    static func agree(_ a: [String: Int], _ b: [String: Int]) -> Bool {
        var common = 0, all = 0
        for key in Set(a.keys).union(b.keys) {
            common += min(a[key] ?? 0, b[key] ?? 0)
            all += max(a[key] ?? 0, b[key] ?? 0)
        }
        return all < 4 || common * 2 >= all
    }

    /// Photos: more pixels, then the larger file, then the original rather than its "… 2" copy. Text: the latest version.
    static func better(_ a: Item, _ b: Item) -> Bool {
        if a.kind != b.kind { return a.kind == .photo }
        if a.kind == .photo {
            if a.pixels != b.pixels { return a.pixels > b.pixels }
            if a.bytes != b.bytes { return a.bytes > b.bytes }
            if a.modified != b.modified { return a.modified < b.modified }
            if a.url.path.count != b.url.path.count { return a.url.path.count < b.url.path.count }
        }
        if a.modified != b.modified { return a.modified > b.modified }
        return a.url.path < b.url.path
    }

    // MARK: - Removal

    /// Checked right before the move: the chosen files that did not change, in groups where an untouched file stays.
    static func removable(_ paths: Set<String>, from groups: [Group]) -> Set<String> {
        var good = Set<String>()
        for group in groups {
            let chosen = group.items.filter { paths.contains($0.id) }
            func unchanged(_ item: Item) -> Bool { FileIdentity(path: item.id) == item.identity }
            guard !chosen.isEmpty, group.items.contains(where: { !paths.contains($0.id) && unchanged($0) }) else { continue }
            good.formUnion(chosen.filter(unchanged).map(\.id))
        }
        return good
    }

    static func canRemove(_ paths: Set<String>, from groups: [Group]) -> Bool { removable(paths, from: groups) == paths }
}
