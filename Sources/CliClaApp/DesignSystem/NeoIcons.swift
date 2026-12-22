import SwiftUI

enum NeoGlyph: String, CaseIterable, Sendable {
    case disk
    case shieldCheck
    case warning
    case lock
    case folderQuestion
    case grid
    case fileHeavy
    case duplicates
    case hammer
    case chip
    case monitor
    case appBox
    case bolt
    case pulse
    case ledger
    case sliders
    case trash
    case search
    case refresh
    case folder
    case eye
    case terminal
    case arrowUp
    case update
    case chevronRight
    case close
    case check
    case cloudUp
    case eyeSlash
    case spark
    case basket

    var symbol: String {
        switch self {
        case .disk: "internaldrive.fill"
        case .shieldCheck: "checkmark.shield.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .lock: "lock.fill"
        case .folderQuestion: "questionmark.folder.fill"
        case .grid: "square.grid.2x2.fill"
        case .fileHeavy: "doc.fill"
        case .duplicates: "square.on.square.fill"
        case .hammer: "hammer.fill"
        case .chip: "cpu"
        case .monitor: "desktopcomputer"
        case .appBox: "app.fill"
        case .bolt: "bolt.fill"
        case .pulse: "waveform.path.ecg"
        case .ledger: "clock.arrow.circlepath"
        case .sliders: "slider.horizontal.3"
        case .trash: "trash.fill"
        case .search: "magnifyingglass"
        case .refresh: "arrow.clockwise"
        case .folder: "folder.fill"
        case .eye: "eye.fill"
        case .terminal: "terminal.fill"
        case .arrowUp: "arrow.up"
        case .update: "arrow.down.circle.fill"
        case .chevronRight: "chevron.right"
        case .close: "xmark"
        case .check: "checkmark"
        case .cloudUp: "icloud.and.arrow.up.fill"
        case .eyeSlash: "eye.slash.fill"
        case .spark: "sparkles"
        case .basket: "tray.and.arrow.down.fill"
        }
    }
}

struct NeoIcon: View {
    let glyph: NeoGlyph
    var size: CGFloat = 16
    var color: Color = NeoTheme.ink

    var body: some View {
        Image(systemName: glyph.symbol)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(color)
            .frame(width: size + 3, height: size + 2)
            .accessibilityHidden(true)
    }
}
