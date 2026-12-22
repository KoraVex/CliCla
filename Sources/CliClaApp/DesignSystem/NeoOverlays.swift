import AppKit
import SwiftUI

// MARK: - Confirmation
/// The only confirmation dialog in the app. System alerts ignore the theme.
struct NeoConfirm: ViewModifier {
    let title: String
    @Binding var isPresented: Bool
    let confirm: String
    var glyph: NeoGlyph = .trash
    var danger = true
    let language: AppLanguage
    let message: () -> String
    let action: () -> Void

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 13) {
                    NeoIcon(glyph: glyph, size: 21, color: .black)
                        .frame(width: 42, height: 42)
                        .outlined(danger ? NeoTheme.peach : NeoTheme.yellow, depth: 3)
                    Text(title).font(NeoTheme.display(21)).fixedSize(horizontal: false, vertical: true)
                }
                let text = message()
                if !text.isEmpty {
                    ScrollView {
                        Text(text).font(NeoTheme.body(13)).foregroundStyle(NeoTheme.inkMuted)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 180).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 12) {
                    Spacer()
                    NeoButton(title: L10n.t("Отмена", "Cancel", lang: language)) { isPresented = false }
                        .keyboardShortcut(.cancelAction)
                    NeoButton(title: confirm, variant: danger ? .danger : .primary) {
                        action()
                        isPresented = false
                    }
                }
            }
            .padding(20)
            .frame(width: 460)
            .foregroundStyle(NeoTheme.ink)
            .neoSheet()
        }
    }
}

/// macOS puts its own rounded blur behind a sheet even when the presentation background is clear.
private struct NeoSheetBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Probe)?.strip() }

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            strip()
            DispatchQueue.main.async { [weak self] in self?.strip() }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func strip() {
            // Only a real sheet: the same view in a normal window must not change that window.
            guard let window, window.sheetParent != nil else { return }
            window.backgroundColor = .clear
            window.hasShadow = false
            for case let blur as NSVisualEffectView in window.contentView?.superview?.subviews ?? [] {
                blur.isHidden = true
            }
        }
    }
}

extension View {
    /// Square frame with a hard shadow, the same as every panel. The system sheet is round and borderless.
    func neoSheet() -> some View {
        background(NeoTheme.surface)
            .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2).allowsHitTesting(false))
            .background(Rectangle().fill(NeoTheme.shadow).offset(x: 6, y: 6))
            .padding(12)
            .presentationBackground(.clear)
            .background(NeoSheetBackdrop())
    }

    func neoConfirm(_ title: String, isPresented: Binding<Bool>, confirm: String, glyph: NeoGlyph = .trash,
                    danger: Bool = true, language: AppLanguage, message: @escaping @autoclosure () -> String,
                    action: @escaping () -> Void) -> some View {
        modifier(NeoConfirm(title: title, isPresented: isPresented, confirm: confirm, glyph: glyph,
                            danger: danger, language: language, message: message, action: action))
    }
}

// MARK: - Loading
struct NeoLoading: View {
    let title: String
    var detail = ""
    /// nil shows an endless animation.
    var fraction: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(NeoTheme.heading(17))
            NeoProgressBar(fraction: fraction, still: reduceMotion).frame(width: 280, height: 18)
            if !detail.isEmpty { Text(detail).font(NeoTheme.micro(11)).foregroundStyle(NeoTheme.inkMuted) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Inline activity mark for rows and toolbars.
struct NeoSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View { NeoProgressBar(fraction: nil, still: reduceMotion).frame(width: 54, height: 12) }
}

struct NeoProgressBar: View {
    let fraction: Double?
    var still = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(NeoTheme.surface)
                if let fraction {
                    Rectangle().fill(NeoTheme.yellow).frame(width: geo.size.width * min(1, max(0, fraction)))
                } else {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { clock in
                        let width = geo.size.width * 0.3
                        let phase = still ? 0.5 : clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.3) / 1.3
                        Rectangle().fill(NeoTheme.yellow).frame(width: width)
                            .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2))
                            .offset(x: (geo.size.width + width) * phase - width)
                    }
                }
            }
            .clipped()
            .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2))
            .background(Rectangle().fill(NeoTheme.shadow).offset(x: 3, y: 3))
        }
    }
}

// MARK: - Selection bar
/// Sticky bottom bar shared by every screen with a multiple selection.
struct NeoActionBar<Actions: View>: View {
    let title: String
    var detail = ""
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(NeoTheme.border).frame(height: 2)
            HStack(spacing: 10) {
                Text(title).font(NeoTheme.heading(13).monospacedDigit())
                Text(detail).font(NeoTheme.micro(11)).foregroundStyle(NeoTheme.inkMuted).lineLimit(1)
                Spacer(minLength: 8)
                actions()
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(NeoTheme.surface)
        }
    }
}
