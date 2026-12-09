import SwiftUI

extension View {
    /// Marks a control that holds a state, such as shuffle or repeat, with an accent dot under
    /// it while `isOn` is true, so the state reads without color alone.
    package func onDot(_ isOn: Bool) -> some View {
        modifier(OnDot(isOn: isOn))
    }
}

private struct OnDot: ViewModifier {
    let isOn: Bool

    private static let diameter: CGFloat = 4
    private static let inset: CGFloat = 4

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if isOn {
                Circle()
                    .fill(Palette.accent)
                    .frame(width: Self.diameter, height: Self.diameter)
                    .padding(.bottom, Self.inset)
                    .accessibilityHidden(true)
            }
        }
    }
}
