import SwiftUI

/// A full-width card that is itself the button, for one of two or three actions that each need a
/// sentence to say what they do. A `prominent` card is the suggested action: it takes the tint
/// and a brand-colored ring. Any other is ringed in a hairline. Unlike ``OptionCard``, a tap acts
/// at once rather than choosing.
package struct ActionCard<Label: View>: View {
    private let prominent: Bool
    private let action: () -> Void
    private let label: Label

    package init(prominent: Bool = false, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.prominent = prominent
        self.action = action
        self.label = label()
    }

    package var body: some View {
        Button(action: action) { label }
            .buttonStyle(ActionCardStyle(prominent: prominent))
    }
}

private struct ActionCardStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        ActionCardBody(prominent: prominent, configuration: configuration)
    }
}

private struct ActionCardBody: View {
    let prominent: Bool
    let configuration: ButtonStyleConfiguration

    private static let padding: CGFloat = 16

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ControlMetrics.containerRadius)
        let content = configuration.label
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Self.padding)
        Group {
            if prominent {
                content.tintedCard(cornerRadius: ControlMetrics.containerRadius, bordered: true)
            } else {
                content
                    .background(Palette.pageBackground, in: shape)
                    .overlay { shape.strokeBorder(Palette.border, lineWidth: 1) }
            }
        }
        .pressDim(configuration.isPressed)
        .libraryHover(shape)
        .contentShape(shape)
    }
}

#Preview("Action cards") {
    VStack(spacing: 12) {
        ActionCard(prominent: true, action: {}) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add Them to My Account").bold()
                Text("Your account gets this iPhone's 9 tunes.").foregroundStyle(.textSecondary)
            }
        }
        ActionCard(action: {}) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Delete Them from This iPhone").bold().foregroundStyle(Palette.danger)
                Text("Your account stays as it is.").foregroundStyle(.textSecondary)
            }
        }
    }
    .padding()
}
