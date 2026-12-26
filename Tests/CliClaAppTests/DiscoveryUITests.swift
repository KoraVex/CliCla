import XCTest
import CliClaCore
import ImageIO
@testable import CliClaApp

final class DiscoveryUITests: XCTestCase {
    func testFirstLaunchFollowsSystemLanguage() {
        XCTAssertEqual(AppLanguage.preferred(["en-US", "ru-US"]), .en)
        XCTAssertEqual(AppLanguage.preferred(["zh-Hans-US", "ru-RU", "en"]), .ru)
        XCTAssertEqual(AppLanguage.preferred(["de-DE"]), .en)
    }

    func testTileAreaAndBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 720, height: 210)
        let sizes = [55.0,25,10,6,3,1]
        let frames = TileLayout.frames(sizes, in: bounds)
        XCTAssertEqual(frames.count, sizes.count)
        for (i,frame) in frames.enumerated() {
            XCTAssertTrue(bounds.insetBy(dx: -0.01, dy: -0.01).contains(frame))
            XCTAssertEqual(frame.width * frame.height, sizes[i] * 1512, accuracy: 0.01)
            for other in frames.prefix(i) {
                XCTAssertFalse(frame.insetBy(dx: 0.01, dy: 0.01).intersects(other))
            }
        }
    }

    func testNestedBlocksStayInsideTheirParent() {
        func entry(_ path: String, _ bytes: Int64, _ children: [SpaceLensEntry] = []) -> SpaceLensEntry {
            SpaceLensEntry(path: path, name: (path as NSString).lastPathComponent, allocatedBytes: bytes, fileCount: 1,
                           isDirectory: !children.isEmpty, shareOfParent: 0, children: children)
        }
        let inner = [entry("/a/x", 40, [entry("/a/x/1", 30)]), entry("/a/y", 30)]
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 400)
        let blocks = TileLayout.blocks([entry("/a", 80, inner), entry("/b", 20)], in: bounds)
        func rect(_ path: String) -> CGRect? { blocks.first { $0.entry?.path == path }?.rect }
        XCTAssertEqual(rect("/a")!.width * rect("/a")!.height, 256_000, accuracy: 1)
        for path in ["/a/x", "/a/y"] { XCTAssertTrue(rect("/a")!.contains(rect(path)!)) }
        XCTAssertTrue(rect("/a/x")!.contains(rect("/a/x/1")!))
        // 10 of 80 bytes in /a are small files. They keep their share instead of inflating the rest.
        XCTAssertEqual(blocks.first { $0.entry == nil && $0.depth == 1 }?.bytes, 10)
        XCTAssertEqual(blocks.last { $0.rect.contains(CGPoint(x: rect("/a/y")!.midX, y: rect("/a/y")!.midY)) }?.entry?.path, "/a/y")
    }

    private func folder() throws -> URL {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("CliClaTest-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testNearTextJoinsIdenticalAndSkipsIgnoredAndLinkedFiles() async throws {
        let folder = try folder()
        let fm = FileManager.default
        let ignore = IgnoreListStore(filePath: folder.appendingPathComponent("ignore.json").path)
        let words = (0..<80).map { "word" + String($0) }.joined(separator: " ")
        for (name, suffix) in [("a.txt",""), ("b.md"," extra"), ("exact.txt",""), ("ignore.txt"," more")] {
            try Data((words + suffix).utf8).write(to: folder.appendingPathComponent(name))
        }
        try Data((0..<80).map { "other" + String($0) }.joined(separator: " ").utf8).write(to: folder.appendingPathComponent("c.txt"))
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86400)], ofItemAtPath: folder.path + "/a.txt")
        try fm.createSymbolicLink(at: folder.appendingPathComponent("link.txt"), withDestinationURL: folder.appendingPathComponent("a.txt"))
        _ = ignore.add(path: folder.appendingPathComponent("ignore.txt").path)
        let result = try await SimilarScan.run(folder, ignore: ignore)
        XCTAssertEqual(result.files, 4)
        XCTAssertEqual(result.groups.map { $0.items.map(\.url.lastPathComponent) }, [["b.md", "exact.txt", "a.txt"]])
        XCTAssertGreaterThanOrEqual(result.groups.first?.score ?? 0, 90)
        try await MainActor.run {
            let model = SimilarModel(result: result)
            let group = try XCTUnwrap(result.groups.first)
            model.selectCopies(group)
            XCTAssertTrue(model.selected.isEmpty, "Text versions differ, so bulk selection must skip them")
            model.selectRest(group)
            XCTAssertEqual(model.selected, Set(group.items.dropFirst().map(\.id)), "Everything alike is chosen on request")
            model.toggle(group.items[0], in: group)
            XCTAssertFalse(model.selected.contains(group.id), "One file of every group must stay")
            model.forget(model.selected)
            XCTAssertTrue(model.groups.isEmpty && model.selected.isEmpty)
        }

        let paths = Set(result.groups[0].items.map(\.id))
        XCTAssertTrue(SimilarScan.removable(paths, from: result.groups).isEmpty, "One file must stay")
        XCTAssertEqual(SimilarScan.removable([folder.path + "/a.txt"], from: result.groups), [folder.path + "/a.txt"])
        // One changed file must not block the others.
        try Data("changed".utf8).write(to: folder.appendingPathComponent("exact.txt"))
        XCTAssertEqual(SimilarScan.removable([folder.path + "/a.txt", folder.path + "/exact.txt"], from: result.groups), [folder.path + "/a.txt"])
        try fm.removeItem(atPath: folder.path + "/b.md")
        XCTAssertTrue(SimilarScan.removable([folder.path + "/a.txt"], from: result.groups).isEmpty, "The kept file is gone")

        try Data("invalid".utf8).write(to: URL(fileURLWithPath: ignore.filePath))
        do { _ = try await SimilarScan.run(folder, ignore: ignore); XCTFail("Damaged exclusions must stop the scan") } catch {}
    }

    /// Files under 1 MB never reach the exact duplicates screen, so they must be offered here.
    func testIdenticalFilesFormAGroupOfCopies() async throws {
        let folder = try folder()
        let text = Data((0..<80).map { "word" + String($0) }.joined(separator: " ").utf8)
        for name in ["one.txt", "one copy.txt", "one copy 2.txt"] { try text.write(to: folder.appendingPathComponent(name)) }
        let result = try await SimilarScan.run(folder, ignore: IgnoreListStore(filePath: folder.path + "/ignore.json"))
        let group = try XCTUnwrap(result.groups.first)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(group.copies, Set(group.items.dropFirst().map(\.id)))
        XCTAssertEqual(group.copies.count, 2)
        await MainActor.run {
            let model = SimilarModel(result: result)
            model.selectCopies(group)
            XCTAssertEqual(model.selected, group.copies)
        }
    }

    /// Two text pages share the white background and layout style. The old 8×8 color average called them 97% similar.
    func testPhotoCopiesMatchAndDifferentPagesDoNot() async throws {
        let folder = try folder()
        func save(_ name: String, _ size: Int, _ type: CFString, quality: Double = 1, _ draw: (CGContext) -> Void) throws {
            let c = CGContext(data: nil, width: size, height: size * 3 / 4, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.scaleBy(x: CGFloat(size) / 800, y: CGFloat(size) / 800)
            c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
            draw(c)
            let to = CGImageDestinationCreateWithURL(folder.appendingPathComponent(name) as CFURL, type, 1, nil)!
            CGImageDestinationAddImage(to, c.makeImage()!, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(to))
        }
        func scene(_ c: CGContext) {
            c.setFillColor(red: 0.3, green: 0.6, blue: 0.95, alpha: 1); c.fill(CGRect(x: 0, y: 250, width: 800, height: 350))
            c.setFillColor(red: 0.2, green: 0.5, blue: 0.2, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 800, height: 250))
            c.setFillColor(red: 1, green: 0.85, blue: 0.2, alpha: 1); c.fillEllipse(in: CGRect(x: 560, y: 420, width: 120, height: 120))
            c.setFillColor(red: 0.6, green: 0.2, blue: 0.15, alpha: 1); c.fill(CGRect(x: 150, y: 150, width: 220, height: 200))
        }
        func page(_ seed: Int) -> (CGContext) -> Void {
            { c in
                c.setFillColor(gray: 0.15, alpha: 1)
                var x = seed
                for line in 0..<14 {
                    x = (x * 1103515245 + 12345) & 0x7fffffff
                    if x % 4 == 0 { continue }
                    c.fill(CGRect(x: 60 + x % 200, y: 40 + line * 38, width: 120 + (x / 7) % 420, height: 14))
                }
            }
        }
        try save("photo.png", 1600, "public.png" as CFString, scene)
        try save("photo-small.jpg", 800, "public.jpeg" as CFString, quality: 0.5, scene)
        try save("page1.png", 1200, "public.png" as CFString, page(7))
        try save("page2.png", 1200, "public.png" as CFString, page(99))
        try save("page3.png", 1200, "public.png" as CFString, page(1234))
        // Pages shot on a desk: grey paper, no flat background. Losing one page is the worst possible mistake.
        for seed in [7, 99, 1234] {
            try save("desk\(seed).jpg", 1600, "public.jpeg" as CFString, quality: 0.8) { c in
                let shade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 0.62, alpha: 1), CGColor(gray: 0.85, alpha: 1)] as CFArray, locations: nil)!
                c.drawLinearGradient(shade, start: .zero, end: CGPoint(x: 800, y: 600), options: [])
                page(seed)(c)
            }
        }
        try save("blank.png", 1200, "public.png" as CFString) { _ in }
        try save("blank2.png", 1000, "public.png" as CFString) { $0.fill(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        let result = try await SimilarScan.run(folder, ignore: IgnoreListStore(filePath: folder.path + "/ignore.json"))
        XCTAssertEqual(result.groups.map { $0.items.map(\.url.lastPathComponent) }, [["photo.png", "photo-small.jpg"]])
        XCTAssertEqual(result.groups.first?.copies.map { ($0 as NSString).lastPathComponent }, ["photo-small.jpg"])

        // Equal size: the earlier file is the original, not its later " 2" copy.
        let photo = folder.appendingPathComponent("photo.png")
        let data = try Data(contentsOf: photo)
        for (name, mark, day) in [("photo.png", 1, 0.0), ("photo 2.png", 2, 1)] {
            let file = folder.appendingPathComponent(name)
            try (data + [UInt8(mark)]).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + day * 86_400)],
                                                  ofItemAtPath: file.path)
        }
        let again = try await SimilarScan.run(folder, ignore: IgnoreListStore(filePath: folder.path + "/ignore.json"))
        XCTAssertEqual(again.groups.first?.items.map(\.url.lastPathComponent), ["photo.png", "photo 2.png", "photo-small.jpg"])
    }

    /// White drawings on a translucent plate vanish on a white background.
    func testTransparentIconsAreComparedByTheirDrawing() async throws {
        let folder = try folder()
        func save(_ name: String, _ size: Int, _ draw: (CGContext) -> Void) throws {
            let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.scaleBy(x: CGFloat(size) / 600, y: CGFloat(size) / 600)
            c.setFillColor(gray: 0.5, alpha: 0.4)
            c.addPath(CGPath(roundedRect: CGRect(x: 40, y: 40, width: 520, height: 520), cornerWidth: 90, cornerHeight: 90, transform: nil))
            c.fillPath()
            c.setStrokeColor(gray: 0.85, alpha: 1); c.setLineWidth(14)
            draw(c)
            let to = CGImageDestinationCreateWithURL(folder.appendingPathComponent(name) as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(to, c.makeImage()!, nil)
            XCTAssertTrue(CGImageDestinationFinalize(to))
        }
        let ring = { (c: CGContext) in c.strokeEllipse(in: CGRect(x: 180, y: 180, width: 240, height: 240)) }
        try save("ring.png", 600, ring)
        try save("ring-small.png", 480, ring)
        try save("frame.png", 600) { $0.stroke(CGRect(x: 190, y: 190, width: 220, height: 220)) }
        let result = try await SimilarScan.run(folder, ignore: IgnoreListStore(filePath: folder.path + "/ignore.json"))
        XCTAssertEqual(result.groups.map { $0.items.map(\.url.lastPathComponent) }, [["ring.png", "ring-small.png"]])
        XCTAssertEqual(result.groups.first?.copies.count, 1)
    }

    /// One screen with another result is another file, even though almost every pixel is equal.
    func testScreensWithDifferentNumbersAreNotCopies() async throws {
        let folder = try folder()
        func save(_ name: String, _ value: String, _ scale: CGFloat, _ type: CFString) throws {
            let c = CGContext(data: nil, width: Int(780 * scale), height: Int(1600 * scale), bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.scaleBy(x: scale, y: scale)
            c.fill(CGRect(x: 0, y: 0, width: 780, height: 1600))
            func text(_ string: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
                    .font: CTFontCreateWithName("Helvetica" as CFString, size, nil),
                    kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 1, alpha: 1)]))
                c.textPosition = CGPoint(x: x, y: y)
                CTLineDraw(line, c)
            }
            text(value, 420, 1080, 110)
            for (row, keys) in ["C%#/", "789x", "456-", "123+", "00.="].enumerated() {
                for (column, key) in keys.enumerated() {
                    c.setFillColor(column == 3 ? CGColor(red: 1, green: 0.6, blue: 0, alpha: 1) : CGColor(gray: 0.3, alpha: 1))
                    c.fillEllipse(in: CGRect(x: 30 + column * 185, y: 850 - row * 185, width: 165, height: 165))
                    text(String(key), CGFloat(90 + column * 185), CGFloat(910 - row * 185), 64)
                }
            }
            let to = CGImageDestinationCreateWithURL(folder.appendingPathComponent(name) as CFURL, type, 1, nil)!
            CGImageDestinationAddImage(to, c.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.5] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(to))
        }
        for (name, value) in [("a", "24,210"), ("b", "24,270"), ("c", "51")] {
            try save(name + ".png", value, 1.5, "public.png" as CFString)
            try save(name + "-sent.jpg", value, 1, "public.jpeg" as CFString)
        }
        let result = try await SimilarScan.run(folder, ignore: IgnoreListStore(filePath: folder.path + "/ignore.json"))
        XCTAssertEqual(Set(result.groups.map { $0.items.map(\.url.lastPathComponent) }),
                       [["a.png", "a-sent.jpg"], ["b.png", "b-sent.jpg"], ["c.png", "c-sent.jpg"]])
    }

    /// Threshold tuning on a prepared folder: names before "__" mark the same scene.
    func testCalibration() async throws {
        guard let path = ProcessInfo.processInfo.environment["CLICLA_CALIBRATION"] else { throw XCTSkip("Set CLICLA_CALIBRATION") }
        if ProcessInfo.processInfo.environment["CLICLA_GROUPS"] != nil {
            let started = Date()
            for group in try await SimilarScan.run(URL(fileURLWithPath: path), progress: { stage, done, total in
                if stage == .verifying && done % 50 == 0 || done % 500 == 0 { FileManager.default.createFile(atPath: ProcessInfo.processInfo.environment["CLICLA_GROUPS"]! + "/\(stage)-\(done)-\(total)-\(Int(Date().timeIntervalSince(started)))s", contents: nil) }
            }).groups {
                print("GROUP", group.kind, group.score, group.items.map { ($0.id == group.id ? "*" : group.copies.contains($0.id) ? "=" : "~") + $0.url.lastPathComponent })
            }
            return
        }
        let items = try await SimilarScan.items(URL(fileURLWithPath: path)).filter { $0.kind == .photo }
        @Sendable func scene(_ i: SimilarScan.Item) -> String { i.url.lastPathComponent.components(separatedBy: "__")[0] }
        try await withThrowingTaskGroup(of: String?.self) { tasks in
            for i in items.indices { tasks.addTask { await SimilarScan.offload {
                items.indices.dropFirst(i + 1).compactMap { j -> String? in
                    let same = scene(items[i]) == scene(items[j]), hit = SimilarScan.similarity(items[i], items[j])
                    if hit == nil { return same ? "PAIR same none" : nil }
                    let m = SimilarScan.measure(items[i], items[j])
                    let gap = "\(m?.worst ?? -1) \(m?.noise ?? -1)", verdict = SimilarScan.verify(items[i], items[j])
                    return "PAIR \(same ? "same" : "diff") \(verdict) gap \(gap) \(SimilarScan.isGraphic(items[i]) || SimilarScan.isGraphic(items[j]) ? "strict" : "photo") \(items[i].url.lastPathComponent) \(items[j].url.lastPathComponent)"
                }.joined(separator: "\n")
            } } }
            for try await line in tasks { if let line, !line.isEmpty { print(line) } }
        }
    }
}
