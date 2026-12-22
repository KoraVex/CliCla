import SwiftUI

/// Row of square segments. One choice is always active.
struct NeoSegments<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let selected = selection == option.value
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(NeoTheme.label(11))
                        .foregroundStyle(selected ? Color.black : NeoTheme.ink)
                        .padding(.horizontal, 12).frame(height: 27)
                        .background(selected ? NeoTheme.yellow : NeoTheme.surface)
                        .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 1.5))
        .fixedSize()
    }
}

struct NeoModes: View {
    let labels: [String]
    @Binding var second: Bool

    var body: some View {
        NeoSegments(options: labels.indices.map { ($0 == 1, labels[$0]) }, selection: $second)
    }
}

// MARK: - Drop-down
/// Square face shared by every drop-down. The list itself stays a native menu.
struct NeoMenuFace: View {
    let title: String
    var icon: NeoGlyph? = nil

    var body: some View {
        HStack(spacing: 7) {
            if let icon { NeoIcon(glyph: icon, size: 12, color: NeoTheme.ink) }
            Text(title).font(NeoTheme.label(11)).lineLimit(1)
            NeoIcon(glyph: .chevronRight, size: 9, color: NeoTheme.ink).rotationEffect(.degrees(90))
        }
        .foregroundStyle(NeoTheme.ink)
        .padding(.horizontal, 10).frame(height: 27)
        .background(NeoTheme.surface)
        .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2))
        .background(Rectangle().fill(NeoTheme.shadow).offset(x: 2, y: 2))
        .contentShape(Rectangle())
    }
}

extension View {
    /// Shows a menu's own label instead of the grey system button.
    func neoMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

struct NeoSelect<Value: Hashable>: View {
    let label: String
    var showsLabel = true
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        let current = options.first { $0.value == selection }?.title ?? ""
        HStack(spacing: 8) {
            if showsLabel {
                Text(label).font(NeoTheme.label(11)).foregroundStyle(NeoTheme.inkMuted)
                    .fixedSize().accessibilityHidden(true)
            }
            Menu {
                Picker(label, selection: $selection) {
                    ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: { NeoMenuFace(title: current) }
            .neoMenu()
            .accessibilityLabel(label)
            .accessibilityValue(current)
        }
    }
}

// MARK: - Stepper
struct NeoStepper: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(NeoTheme.body(12).monospacedDigit())
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                NeoButton(title: "−", compact: true, disabled: value <= range.lowerBound) { move(-step) }
                    .accessibilityLabel((ru ? "Меньше. " : "Decrease. ") + title)
                NeoButton(title: "+", compact: true, disabled: value >= range.upperBound) { move(step) }
                    .accessibilityLabel((ru ? "Больше. " : "Increase. ") + title)
            }
        }
    }

    private var ru: Bool { locale.language.languageCode == "ru" }

    private func move(_ delta: Int) { value = min(range.upperBound, max(range.lowerBound, value + delta)) }
}
