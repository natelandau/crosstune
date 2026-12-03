import SwiftUI

/// One of two or three offers that each need two lines: a 12pt card on the grouped surface,
/// ringed in the accent and filled with the tint when chosen, with the pointer's highlight in the
/// card's shape. With Differentiate Without Color on, the chosen card also shows a checkmark.
/// Its content draws secondary text in the `.textSecondary` style, which changes to hold contrast
/// on a chosen card's tint, where `Palette.textSecondary` does not.
package struct OptionCard<Content: View>: View {
    private let isChosen: Bool
    private let action: () -> Void
    private let content: Content

    package init(isChosen: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.isChosen = isChosen
        self.action = action
        self.content = content()
    }

    package var body: some View {
        Button(action: action) { content.environment(\.isOnTint, isChosen) }
            .buttonStyle(OptionCardStyle(isChosen: isChosen))
            .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private struct OptionCardStyle: ButtonStyle {
    let isChosen: Bool

    func makeBody(configuration: Configuration) -> some View {
        OptionCardBody(isChosen: isChosen, configuration: configuration)
    }
}

private struct OptionCardBody: View {
    let isChosen: Bool
    let configuration: ButtonStyleConfiguration

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ControlMetrics.containerRadius)
        HStack(alignment: .top, spacing: 8) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
            if differentiateWithoutColor {
                // Every card keeps the checkmark's room, so a choice never wraps its text again.
                Image(systemName: "checkmark")
                    .font(.platform(.subheadline).weight(.semibold))
                    .foregroundStyle(Palette.onTint(colorScheme))
                    .opacity(isChosen ? 1 : 0)
                    .accessibilityHidden(true)
            }
        }
        .padding(12)
        .background(isChosen ? Palette.tint(colorScheme) : .clear, in: shape)
        // The tint is translucent, so it sits on the card's own surface.
        .background(Palette.groupedSurface, in: shape)
        .overlay {
            shape.strokeBorder(isChosen ? Palette.accent : Palette.border, lineWidth: isChosen ? 2 : 1)
        }
        .pressDim(configuration.isPressed)
        .phoneAnimation(Motion.state, value: isChosen)
        .libraryHover(shape)
        .contentShape(shape)
    }
}

#Preview("Option cards") {
    HStack {
        OptionCard(isChosen: true, action: {}) { Text("Yearly\nSave 17%") }
        OptionCard(isChosen: false, action: {}) { Text("Monthly\n$4") }
    }
    .padding()
}
