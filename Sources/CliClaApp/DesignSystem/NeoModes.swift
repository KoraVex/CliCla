import SwiftUI

struct NeoModes: View {
    let labels: [String]
    @Binding var second: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { i in
                let selected = second == (i == 1)
                Button { second = i == 1 } label: {
                    Text(labels[i])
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
    }
}
