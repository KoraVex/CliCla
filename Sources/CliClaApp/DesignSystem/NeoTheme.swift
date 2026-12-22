import SwiftUI

enum NeoTheme {
    private static func tone(_ hex: Int, dark: Int? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? (dark ?? hex) : hex
            return NSColor(srgbRed: CGFloat(value >> 16) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }

    static let yellow = tone(0xFDC800)
    static let violet = tone(0x432DD7)
    static let mint = tone(0x86EDB2)
    static let lilac = tone(0xC6BCFF)
    static let peach = tone(0xFFA888)
    static let desktopBg = tone(0xFBFBF9, dark: 0x171820)
    static let surface = tone(0xFFFFFF, dark: 0x292B36)
    static let surfaceInset = tone(0xF0EFF6, dark: 0x373946)
    static let surfaceHover = tone(0xFFF4BD, dark: 0x504729)
    static let ink = tone(0x1C293C, dark: 0xFBFBF9)
    static let inkMuted = tone(0x505568, dark: 0xCFD2DF)
    /// Lines around surfaces. Black on a dark window cannot be seen, so the dark theme draws them light.
    static let border = tone(0x000000, dark: 0x9A9FB4)
    static let borderSubtle = tone(0xADAFBB, dark: 0x707483)
    static let shadow = tone(0x000000, dark: 0x4B4F60)
    static let cobalt = tone(0x432DD7, dark: 0xB8AEFF)
    static let phosphor = tone(0x08753B, dark: 0x76ECA7)
    static let amber = tone(0x944600, dark: 0xFFC162)
    static let crimson = tone(0xC01E23, dark: 0xFF9699)
    static let teal = tone(0x00686C, dark: 0x69E7E4)
    static let slate = inkMuted

    /// Chosen in Settings. Views are rebuilt when it changes.
    nonisolated(unsafe) static var textScale: CGFloat = 1

    static func display(_ size: CGFloat) -> Font { .system(size: max(21, size) * textScale, weight: .black) }
    static func heading(_ size: CGFloat = 15) -> Font { .system(size: max(13, size) * textScale, weight: .bold) }
    static func body(_ size: CGFloat = 13, weight: Font.Weight = .medium) -> Font {
        .system(size: max(13, size) * textScale, weight: weight)
    }
    static func label(_ size: CGFloat = 12) -> Font { .system(size: max(12, size) * textScale, weight: .bold) }
    static func micro(_ size: CGFloat = 12) -> Font {
        .system(size: max(12, size) * textScale, weight: .medium, design: .monospaced)
    }
}

enum TextSize: String, CaseIterable {
    case regular, large, largest
    static let key = "clicla.textSize.v1"
    var scale: CGFloat {
        switch self {
        case .regular: 1
        case .large: 1.12
        case .largest: 1.25
        }
    }
}

extension View {
    func outlined(_ fill: Color, depth: CGFloat = 4) -> some View {
        background(fill)
            .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2).allowsHitTesting(false))
            .background(Rectangle().fill(NeoTheme.shadow).offset(x: depth, y: depth))
    }
}
