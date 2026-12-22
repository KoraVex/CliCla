import SwiftUI
import AppKit
import CliClaCore

// MARK: - Panel
struct NeoPanel<Content: View>: View {
    var title: String? = nil
    var badge: String? = nil
    var accent: Color? = nil
    var padding: CGFloat = 14
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack(spacing: 8) {
                    if let accent {
                        Rectangle()
                            .fill(accent)
                            .frame(width: 8, height: 8)
                    }
                    Text(title)
                        .font(NeoTheme.label(11))
                        .foregroundStyle(NeoTheme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let badge {
                        Text(badge)
                            .font(NeoTheme.micro(10.5))
                            .foregroundStyle(NeoTheme.inkMuted)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(NeoTheme.surfaceInset)

                Rectangle()
                    .fill(NeoTheme.border)
                    .frame(height: 1.5)
            }

            content()
                .padding(padding)
        }
        .background(NeoTheme.surface)
        .overlay(
            Rectangle()
                .strokeBorder(NeoTheme.border, lineWidth: 2)
        )
        .background(
            Rectangle()
                .fill(NeoTheme.shadow)
                .offset(x: 3, y: 3)
        )
    }
}

// MARK: - Button (Physical press offset)
enum NeoButtonVariant {
    case primary
    case secondary
    case safe
    case danger
    case ghost
}

struct NeoButton: View {
    @Environment(\.locale) private var locale
    let title: String
    var icon: NeoGlyph? = nil
    var variant: NeoButtonVariant = .secondary
    var compact: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: compact ? 6 : 9) {
                if let icon {
                    NeoIcon(glyph: icon, size: compact ? 12 : 14, color: foregroundColor)
                }
                if !title.isEmpty {
                    Text(title)
                        .font(compact ? NeoTheme.label(11) : NeoTheme.label(12))
                        .foregroundStyle(foregroundColor)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, title.isEmpty ? (compact ? 6 : 8) : (compact ? 9 : 13))
            .padding(.vertical, compact ? 6 : 9)
        }
        .buttonStyle(NeoButtonStyle(
            fill: fillColor,
            border: borderColor,
            showShadow: variant != .ghost,
            disabled: disabled
        ))
        .disabled(disabled)
        .accessibilityLabel(spokenTitle)
    }

    private var spokenTitle: String {
        if !title.isEmpty { return title }
        let ru = locale.language.languageCode == "ru"
        switch icon {
        case .eye: return ru ? "Быстрый просмотр" : "Quick Look"
        case .eyeSlash: return ru ? "Добавить в исключения" : "Ignore"
        case .folder: return ru ? "Показать в Finder" : "Reveal in Finder"
        case .chevronRight: return ru ? "Открыть папку" : "Open folder"
        case .trash: return ru ? "В Корзину" : "Move to Trash"
        default: return icon?.rawValue ?? ""
        }
    }

    private var fillColor: Color {
        switch variant {
        case .primary: return NeoTheme.yellow
        case .secondary: return NeoTheme.surface
        case .safe: return NeoTheme.mint
        case .danger: return Color(red: 220/255, green: 38/255, blue: 38/255)
        case .ghost: return Color.clear
        }
    }

    private var foregroundColor: Color {
        switch variant {
        case .danger: return Color.white
        case .primary, .safe: return .black
        case .secondary, .ghost: return NeoTheme.ink
        }
    }

    private var borderColor: Color {
        switch variant {
        case .ghost: return Color.clear
        default: return NeoTheme.border
        }
    }
}

private struct NeoButtonStyle: ButtonStyle {
    let fill: Color
    let border: Color
    let showShadow: Bool
    let disabled: Bool
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && !disabled
        let depth: CGFloat = showShadow && !pressed ? (isHovering ? 4 : 2) : 0
        configuration.label
            .contentShape(Rectangle())
            .background(isHovering && !showShadow ? NeoTheme.surfaceHover : fill)
            .overlay(Rectangle().strokeBorder(border, lineWidth: 2))
            .background(Rectangle().fill(NeoTheme.shadow).offset(x: depth, y: depth).opacity(depth > 0 ? 1 : 0))
            .offset(x: pressed ? 2 : 0, y: pressed ? 2 : 0)
            .opacity(disabled ? 0.45 : 1.0)
            .onHover { isHovering = $0 }
    }
}

// MARK: - Neo Hardware Toggle Switch (OFF = left, ON = right)
struct NeoToggle: View {
    let label: String
    @Binding var isOn: Bool
    var onColor: Color = NeoTheme.cobalt
    var offColor: Color = NeoTheme.slate

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Rectangle()
                    .fill(isOn ? onColor.opacity(0.22) : NeoTheme.surfaceInset)
                    .frame(width: 40, height: 20)
                    .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2))

                Rectangle()
                    .fill(isOn ? onColor : offColor)
                    .frame(width: 14, height: 12)
                    .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 1.5))
                    .padding(.horizontal, 4)
            }
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(label, isOn: $isOn) }
    }
}

// MARK: - Neo Checkbox
struct NeoCheckbox: View {
    let label: String
    let isChecked: Bool
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Rectangle()
                    .fill(isChecked ? NeoTheme.violet : NeoTheme.surface)
                    .frame(width: 20, height: 20)
                    .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2))

                if isChecked {
                    NeoIcon(glyph: .check, size: 11, color: .white)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(label, isOn: Binding(get: { isChecked }, set: { _ in action() })).toggleStyle(.checkbox)
        }
        .opacity(disabled ? 0.35 : 1)
        .disabled(disabled)
    }
}

/// Checkbox bound to a value, with an optional visible title.
struct NeoCheckRow: View {
    let title: String
    var showsTitle = true
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            NeoCheckbox(label: title, isChecked: isOn) { isOn.toggle() }
            if showsTitle {
                Text(title).font(NeoTheme.body(13)).fixedSize(horizontal: false, vertical: true)
                    .onTapGesture { isOn.toggle() }.accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Neo Tag / Status Chip
struct NeoTag: View {
    let text: String
    var color: Color = NeoTheme.slate
    var inverted: Bool = false

    var body: some View {
        Text(text.uppercased())
            .font(NeoTheme.micro(9.5))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(NeoTheme.ink)
            .background(inverted ? color.opacity(0.22) : NeoTheme.surfaceInset)
            .overlay(
                Rectangle()
                    .strokeBorder(inverted ? NeoTheme.border : color.opacity(0.55), lineWidth: 1.5)
            )
    }
}

// MARK: - Unified Neo Page Header
struct NeoPageHeader<Actions: View>: View {
    let glyph: NeoGlyph
    let title: String
    let subtitle: String
    var metric: String? = nil
    var accent: Color = NeoTheme.cobalt
    @ViewBuilder var actions: () -> Actions

    init(
        glyph: NeoGlyph,
        title: String,
        subtitle: String,
        metric: String? = nil,
        accent: Color = NeoTheme.cobalt,
        @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }
    ) {
        self.glyph = glyph
        self.title = title
        self.subtitle = subtitle
        self.metric = metric
        self.accent = accent
        self.actions = actions
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                Rectangle()
                    .fill(accent == NeoTheme.phosphor ? NeoTheme.mint : accent == NeoTheme.amber ? NeoTheme.peach : NeoTheme.yellow)
                    .frame(width: 38, height: 38)
                    .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2))
                NeoIcon(glyph: glyph, size: 20, color: .black)
            }
            .background(Rectangle().fill(NeoTheme.shadow).offset(x: 2, y: 2))

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 8) {
                    Text(title)
                        .font(NeoTheme.display(21))
                        .foregroundStyle(NeoTheme.ink)
                    if let metric, !metric.isEmpty {
                        NeoTag(text: metric, color: NeoTheme.inkMuted)
                    }
                }
                Text(subtitle)
                    .font(NeoTheme.body(11.5, weight: .regular))
                    .foregroundStyle(NeoTheme.inkMuted)
                    .lineLimit(2)
            }

            Spacer(minLength: 10)

            HStack(spacing: 8) {
                actions()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(NeoTheme.surface)
        .overlay(
            VStack {
                Spacer()
                Rectangle().fill(NeoTheme.border).frame(height: 2)
            }
        )
    }
}

// MARK: - Neo Empty State
struct NeoEmptyState: View {
    let glyph: NeoGlyph
    let title: String
    let description: String
    var actionTitle: String? = nil
    var actionDisabled: Bool = false
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Rectangle()
                    .fill(NeoTheme.lilac)
                    .frame(width: 56, height: 56)
                    .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2))
                    .background(Rectangle().fill(NeoTheme.shadow).offset(x: 3, y: 3))
                NeoIcon(glyph: glyph, size: 28, color: .black)
            }

            VStack(spacing: 5) {
                Text(title)
                    .font(NeoTheme.heading(17))
                    .foregroundStyle(NeoTheme.ink)
                Text(description)
                    .font(NeoTheme.body(12, weight: .regular))
                    .foregroundStyle(NeoTheme.inkMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            if let actionTitle, let action {
                NeoButton(
                    title: actionTitle,
                    icon: .search,
                    variant: .primary,
                    disabled: actionDisabled,
                    action: action
                )
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}

// MARK: - Neo Search Field
struct NeoSearchField: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        HStack(spacing: 8) {
            NeoIcon(glyph: .search, size: 13, color: NeoTheme.inkMuted)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(NeoTheme.body(12))
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    NeoIcon(glyph: .close, size: 11, color: NeoTheme.inkMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(NeoTheme.surface)
        .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2))
    }
}

// MARK: - Neo Row Container (Hoverable, crisp retro list item)
struct NeoRowCard<Content: View>: View {
    var accentBar: Color? = nil
    var isSelected: Bool = false
    @ViewBuilder var content: () -> Content
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 0) {
            if let accentBar {
                Rectangle()
                    .fill(accentBar)
                    .frame(width: 4)
            }
            content()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(isSelected ? NeoTheme.surfaceHover : isHovering ? NeoTheme.surfaceInset : NeoTheme.surface)
        .overlay(
            Rectangle()
                .strokeBorder(isSelected ? NeoTheme.cobalt : NeoTheme.border, lineWidth: isSelected ? 2 : 1.5)
        )
        .onHover { isHovering = $0 }
    }
}

struct NeoAppIconView: View {
    let appPath: String
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            Rectangle()
                .fill(NeoTheme.surfaceInset)
                .frame(width: size + 6, height: size + 6)
                .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 1.5))
            Image(nsImage: NSWorkspace.shared.icon(forFile: appPath))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        }
    }
}
