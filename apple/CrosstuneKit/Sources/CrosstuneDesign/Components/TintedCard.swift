import SwiftUI

extension View {
    /// Fills the view with the strong tint, the Plan comparison's Premium column, over the page
    /// background, for an offer or a choice that stands out from what sits around it. `bordered`
    /// rings it in the brand color. Its secondary text and text buttons take `Palette.onTint`,
    /// since secondary text and the accent fall under 4.5:1 on the tint.
    package func tintedCard(cornerRadius: CGFloat, bordered: Bool = false) -> some View {
        modifier(TintedCard(cornerRadius: cornerRadius, bordered: bordered))
    }
}

private struct TintedCard: ViewModifier {
    let cornerRadius: CGFloat
    let bordered: Bool

    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        content
            .environment(\.isOnTint, true)
            .background(Palette.tintStrong(scheme), in: shape)
            // The tint is translucent, so it sits on a known background whatever is under the card.
            .background(Palette.pageBackground, in: shape)
            .overlay {
                if bordered {
                    shape.strokeBorder(Palette.brand, lineWidth: 1)
                }
            }
    }
}
