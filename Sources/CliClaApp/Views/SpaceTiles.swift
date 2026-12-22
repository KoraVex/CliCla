import SwiftUI
import CliClaCore

/// Recursively split along the longer axis, keeping the area proportional to allocated bytes.
enum TileLayout {
    static func frames(_ weights: [Double], in bounds: CGRect) -> [CGRect] {
        guard weights.count > 1 else { return weights.isEmpty ? [] : [bounds] }
        let total = weights.reduce(0, +)
        var split = 1
        var left = weights[0]
        while split < weights.count - 1 && abs(left + weights[split] - total / 2) < abs(left - total / 2) {
            left += weights[split]
            split += 1
        }
        let wide = bounds.width >= bounds.height
        let ratio = total > 0 ? left / total : Double(split) / Double(weights.count)
        let (a,b) = bounds.divided(atDistance: (wide ? bounds.width : bounds.height) * ratio,
                                    from: wide ? .minXEdge : .minYEdge)
        return frames(Array(weights.prefix(split)), in: a) + frames(Array(weights.dropFirst(split)), in: b)
    }
}

struct SpaceTiles: View {
    let entries: [SpaceLensEntry]
    let other: String
    let open: (SpaceLensEntry?) -> Void
    @State private var hovered: Int?

    var body: some View {
        let count = min(10, entries.count)
        let tail = entries.dropFirst(count).reduce(Int64(0)) { $0 + $1.allocatedBytes }
        let weights = entries.prefix(count).map { $0.allocatedBytes } + (tail > 0 ? [tail] : [])
        let colors = [NeoTheme.lilac, NeoTheme.yellow, NeoTheme.mint, NeoTheme.peach]
        GeometryReader { geo in
            let frames = TileLayout.frames(weights.map(Double.init), in: CGRect(origin: .zero, size: geo.size))
            ForEach(weights.indices, id: \.self) { i in
                let entry = i < count ? entries[i] : nil
                let rect = frames[i]
                let name = entry?.name ?? other
                let size = ByteFormat.string(weights[i])
                Button { open(entry) } label: {
                    ZStack {
                        Rectangle().fill(entry == nil ? Color.gray.opacity(0.45) : colors[i % colors.count])
                        if rect.width >= 45 && rect.height >= 21 {
                            VStack(spacing: 4) {
                                Text(name).font(NeoTheme.heading(13)).truncationMode(.middle)
                                if rect.height > 46 { Text(size).font(NeoTheme.micro(11)) }
                            }
                            .lineLimit(1).padding(.horizontal, 6)
                            .foregroundStyle(entry == nil ? NeoTheme.ink : Color.black)
                        }
                    }
                    .frame(width: rect.width, height: rect.height).clipped()
                    .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: hovered == i ? 3 : 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(name + " · " + size)
                .accessibilityLabel(name + " · " + size)
                .onHover { inside in hovered = inside ? i : nil }
                .position(x: rect.midX, y: rect.midY)
            }
        }
        .frame(height: 214)
        .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2))
    }
}
