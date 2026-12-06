import SwiftUI

extension View {
    /// Set `entered` once the page has landed, so a piece's entrance plays after its page
    /// arrives. Reduce Motion callers start `entered` true.
    func entersWhenLanded(_ entered: Binding<Bool>) -> some View {
        modifier(LandedEntrance(entered: entered))
    }
}

struct LandedEntrance: ViewModifier {
    @Binding var entered: Bool

    @Environment(\.walkthroughPageLanded) private var landed

    func body(content: Content) -> some View {
        content.onChange(of: landed, initial: true) {
            if landed { entered = true }
        }
    }
}
