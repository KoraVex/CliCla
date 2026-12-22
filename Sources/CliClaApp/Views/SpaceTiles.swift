import CliClaCore
import SwiftUI

/// Squarified treemap: every rectangle keeps its exact share of the area and stays close to a square.
enum TileLayout {
    static func frames(_ weights: [Double], in bounds: CGRect) -> [CGRect] {
        let total = weights.reduce(0, +)
        guard total > 0, bounds.width > 0, bounds.height > 0 else { return weights.map { _ in CGRect(origin: bounds.origin, size: .zero) } }
        let order = weights.indices.sorted { weights[$0] == weights[$1] ? $0 < $1 : weights[$0] > weights[$1] }
        let scale = bounds.width * bounds.height / total
        var result = [CGRect](repeating: CGRect(origin: bounds.origin, size: .zero), count: weights.count)
        var rest = bounds
        var start = 0
        while start < order.count {
            let side = max(min(rest.width, rest.height), 0.0001)
            var end = start
            var sum = 0.0
            var worst = Double.infinity
            while end < order.count {
                let area = weights[order[end]] * scale
                let next = sum + area
                let smallest = max(area, 1e-9), largest = weights[order[start]] * scale
                let ratio = max(side * side * largest / (next * next), next * next / (side * side * smallest))
                if end > start && ratio > worst { break }
                worst = ratio
                sum = next
                end += 1
            }
            let vertical = rest.width >= rest.height
            let thickness = end == order.count ? (vertical ? rest.width : rest.height) : sum / side
            var offset = 0.0
            for index in order[start..<end] {
                let length = sum > 0 ? weights[index] * scale / sum * side : 0
                result[index] = vertical
                    ? CGRect(x: rest.minX, y: rest.minY + offset, width: thickness, height: length)
                    : CGRect(x: rest.minX + offset, y: rest.minY, width: length, height: thickness)
                offset += length
            }
            if vertical { rest = CGRect(x: rest.minX + thickness, y: rest.minY, width: max(0, rest.width - thickness), height: rest.height) }
            else { rest = CGRect(x: rest.minX, y: rest.minY + thickness, width: rest.width, height: max(0, rest.height - thickness)) }
            start = end
        }
        return result
    }

    struct Block {
        /// nil collects everything too small to draw on its own.
        let entry: SpaceLensEntry?
        let bytes: Int64
        let rect: CGRect
        let depth: Int
        let color: Int
        let hasHeader: Bool
    }

    static let header: CGFloat = 20

    /// Parents come before their contents, so the last hit is the deepest one.
    static func blocks(_ entries: [SpaceLensEntry], in bounds: CGRect, depth: Int = 0, color: Int? = nil,
                       remainder: Int64 = 0) -> [Block] {
        let limit = [24, 14, 8][min(depth, 2)]
        let total = entries.reduce(Int64(0)) { $0 + $1.allocatedBytes } + remainder
        guard total > 0 else { return [] }
        // A tile below about 60 pt² cannot be read or clicked.
        let area = bounds.width * bounds.height
        let shown = entries.prefix(limit).prefix { Double($0.allocatedBytes) / Double(total) * area >= (depth == 0 ? 220 : 90) }
        let tail = total - shown.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        let rects = frames(shown.map { Double($0.allocatedBytes) } + (tail > 0 ? [Double(tail)] : []), in: bounds)
        var result = [Block]()
        for (i, entry) in shown.enumerated() {
            let rect = rects[i]
            let tint = color ?? i
            let nest = depth < 2 && !entry.children.isEmpty && rect.width >= 70 && rect.height >= 54
            result.append(Block(entry: entry, bytes: entry.allocatedBytes, rect: rect, depth: depth, color: tint, hasHeader: nest))
            guard nest else { continue }
            let inner = CGRect(x: rect.minX + 4, y: rect.minY + header, width: rect.width - 8, height: rect.height - header - 4)
            let known = entry.children.reduce(Int64(0)) { $0 + $1.allocatedBytes }
            result += blocks(entry.children, in: inner, depth: depth + 1, color: tint, remainder: max(0, entry.allocatedBytes - known))
        }
        if tail > 0, let rect = rects.last {
            result.append(Block(entry: nil, bytes: tail, rect: rect, depth: depth, color: color ?? 0, hasHeader: false))
        }
        return result
    }
}

struct SpaceTiles: View {
    let entries: [SpaceLensEntry]
    let language: AppLanguage
    let picked: Set<String>
    let open: (SpaceLensEntry) -> Void
    let pick: (SpaceLensEntry) -> Void
    let explain: (SpaceLensEntry) -> Void
    let showAll: () -> Void
    @State private var hovered: Int?
    @State private var pinned: SpaceLensEntry?

    private func t(_ ru: String, _ en: String) -> String { L10n.t(ru, en, lang: language) }
    private static let palette = [NeoTheme.yellow, NeoTheme.lilac, NeoTheme.mint, NeoTheme.peach]

    var body: some View {
        GeometryReader { geo in
            let blocks = TileLayout.blocks(entries, in: CGRect(origin: .zero, size: CGSize(width: geo.size.width, height: max(0, geo.size.height - 30))))
            VStack(spacing: 0) {
                Canvas { context, _ in draw(blocks, in: context) }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case let .active(point) = phase {
                            let hit = blocks.lastIndex { $0.rect.contains(point) }
                            if hovered != hit { hovered = hit }
                            pinned = hit.flatMap { blocks[$0].entry }
                        } else { hovered = nil }
                    }
                    .gesture(SpatialTapGesture().onEnded { tap in
                        guard let hit = blocks.last(where: { $0.rect.contains(tap.location) }) else { return }
                        guard let entry = hit.entry else { showAll(); return }
                        if NSEvent.modifierFlags.contains(.option) { pick(entry) } else { open(entry) }
                    })
                    .contextMenu {
                        if let entry = pinned {
                            Text(entry.name)
                            Button(entry.isDirectory ? t("Открыть папку", "Open folder") : t("Объяснить", "Explain")) { open(entry) }
                            Button(picked.contains(entry.path) ? t("Убрать из сборщика", "Remove from collector") : t("В сборщик", "Add to collector")) { pick(entry) }
                            Button(t("Показать в Finder", "Reveal in Finder")) {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)])
                            }
                            Button(t("Что это?", "What is this?")) { explain(entry) }
                        }
                    }
                    .accessibilityLabel(t("Карта папок. Те же объекты есть в списке ниже.", "Folder map. The same items are listed below."))
                Rectangle().fill(NeoTheme.border).frame(height: 2)
                readout(hovered.flatMap { blocks.indices.contains($0) ? blocks[$0] : nil })
            }
        }
        .background(NeoTheme.surface)
        .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2).allowsHitTesting(false))
        .background(Rectangle().fill(NeoTheme.shadow).offset(x: 4, y: 4))
        .onChange(of: entries) { hovered = nil; pinned = nil }
    }

    private func readout(_ block: TileLayout.Block?) -> some View {
        HStack(spacing: 8) {
            if let block {
                NeoIcon(glyph: block.entry?.isDirectory == false ? .fileHeavy : .folder, size: 12)
                Text(block.entry.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? t("Мелкие объекты", "Small items"))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 10)
                Text(ByteFormat.string(block.bytes)).font(NeoTheme.heading(13).monospacedDigit())
            } else {
                Text(t("Нажмите, чтобы войти. ⌥ и нажатие добавляют объект в сборщик. Файлы светлее папок.",
                       "Click to enter. ⌥-click adds an item to the collector. Files are lighter than folders."))
                    .foregroundStyle(NeoTheme.inkMuted)
                Spacer()
            }
        }
        .font(NeoTheme.body(12)).padding(.horizontal, 11).frame(height: 28)
        .background(NeoTheme.surfaceInset)
        .accessibilityHidden(true)
    }

    private func draw(_ blocks: [TileLayout.Block], in context: GraphicsContext) {
        for (i, block) in blocks.enumerated() {
            let rect = block.rect
            guard rect.width >= 1, rect.height >= 1 else { continue }
            let path = Path(rect)
            if let entry = block.entry {
                context.fill(path, with: .color(Self.palette[block.color % Self.palette.count]))
                let light = entry.isDirectory ? Double(block.depth) * 0.2 : 0.7
                if light > 0 { context.fill(path, with: .color(.white.opacity(light))) }
            } else {
                context.fill(path, with: .color(block.depth == 0 ? NeoTheme.surfaceInset : .black.opacity(0.06)))
            }
            let chosen = block.entry.map { picked.contains($0.path) } ?? false
            if chosen { context.fill(path, with: .color(NeoTheme.violet.opacity(0.45))) }
            if hovered == i && !chosen { context.fill(path, with: .color(.white.opacity(0.35))) }
            let line: CGFloat = hovered == i || chosen ? 3 : block.depth == 0 ? 2 : 1
            context.stroke(Path(rect.insetBy(dx: line / 2, dy: line / 2)), with: .color(.black.opacity(block.depth == 0 || line == 3 ? 1 : 0.55)), lineWidth: line)
            label(block, in: context)
        }
    }

    private func label(_ block: TileLayout.Block, in context: GraphicsContext) {
        let rect = block.rect
        guard rect.width >= 46, rect.height >= 18, block.entry != nil || rect.width >= 70 else { return }
        var inside = context
        inside.clip(to: Path(rect.insetBy(dx: 4, dy: 1)))
        let color: Color = block.entry == nil && block.depth == 0 ? NeoTheme.ink : .black
        let name = block.entry?.name ?? t("Мелкие", "Small")
        let size = context.resolve(Text(ByteFormat.string(block.bytes)).font(NeoTheme.micro(11)).foregroundStyle(color))
        let sizeWidth = size.measure(in: rect.size).width
        let small = block.depth > 0
        func title(_ width: CGFloat) -> GraphicsContext.ResolvedText {
            // Canvas text wraps instead of truncating, so shorten it by measured width.
            var value = name
            let font: Font = small ? .system(size: 11, weight: .semibold) : NeoTheme.heading(13)
            func made(_ s: String) -> GraphicsContext.ResolvedText { context.resolve(Text(s).font(font).foregroundStyle(color)) }
            var text = made(value)
            while value.count > 2, text.measure(in: CGSize(width: 10_000, height: 40)).width > width {
                value.removeLast()
                text = made(value + "…")
            }
            return text
        }
        if block.hasHeader || rect.height < 38 {
            let y = block.hasHeader ? rect.minY + TileLayout.header / 2 + 1 : rect.midY
            let both = rect.width > sizeWidth + 70
            inside.draw(title(rect.width - 14 - (both ? sizeWidth + 8 : 0)), at: CGPoint(x: rect.minX + 7, y: y), anchor: .leading)
            if both { inside.draw(size, at: CGPoint(x: rect.maxX - 7, y: y), anchor: .trailing) }
        } else {
            inside.draw(title(rect.width - 14), at: CGPoint(x: rect.minX + 7, y: rect.minY + 13), anchor: .leading)
            if rect.width >= sizeWidth + 14 { inside.draw(size, at: CGPoint(x: rect.minX + 7, y: rect.minY + 29), anchor: .leading) }
        }
    }
}
