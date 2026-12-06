#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The tune's card that the everything, recording, and practice pages carry from one to the
    /// next. Use it for any page whose drawing sits on that card: its fill is the matched piece,
    /// and `content` draws at its own size, scaled down when the card is taller than its room so
    /// it never draws over the words below.
    struct WalkthroughCardStage<Content: View>: View {
        let cardNamespace: Namespace.ID
        @ViewBuilder let content: Content

        /// The contents at their own size, and the height the page offers them.
        @State private var contentSize: CGSize = .zero
        @State private var room: CGFloat = 0

        var body: some View {
            let scale = WalkthroughLayout.fitScale(content: contentSize.height, room: room)
            // Nothing draws until both are measured, so no frame shows the card at its own size
            // spilling past its room.
            let isMeasured = contentSize.height > 0 && room > 0
            Color.clear
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { room = $0 }
                .overlay {
                    ZStack {
                        // The fill takes the scaled contents' size, so the carried frame ends
                        // where the card draws.
                        RoundedRectangle(cornerRadius: WalkthroughLayout.cardCornerRadius)
                            .fill(Palette.surface)
                            .matchedGeometryEffect(
                                id: WalkthroughGeometryID.card(isMeasured: isMeasured), in: cardNamespace
                            )
                            .frame(width: contentSize.width * scale, height: contentSize.height * scale)
                        content
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGSize.self, of: \.size) { contentSize = $0 }
                            .scaleEffect(scale)
                    }
                    .opacity(isMeasured ? 1 : 0)
                }
        }
    }
#endif
