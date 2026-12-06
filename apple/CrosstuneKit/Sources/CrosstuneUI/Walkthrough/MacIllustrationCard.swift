import CrosstuneDesign
import SwiftUI

#if os(macOS)
    /// The raised card a Mac page's drawing sits on, so the drawing reads as a picture of the
    /// app rather than the app. Keep the card outside the page's transition and put the
    /// transitioning drawing in `content`, so the card stays still while only the drawing
    /// changes.
    ///
    /// The drawing is laid out in the iPhone's drawing box, then grown or shrunk as one piece to
    /// fit the card, so sample text, pills, and chips keep the drawing's proportions. A
    /// `scaleEffect` keeps text, shapes, and `Canvas` sharp: SwiftUI draws them at the final
    /// size. Never a `drawingGroup` or `compositingGroup` here, which would draw it as a bitmap
    /// first and blur it.
    struct MacIllustrationCard<Content: View>: View {
        private let content: Content

        init(@ViewBuilder content: () -> Content) {
            self.content = content()
        }

        var body: some View {
            let drawingSize = WalkthroughLayout.macDrawingSize
            let maxSize = WalkthroughLayout.macCardMaxSize
            let shape = RoundedRectangle(cornerRadius: WalkthroughLayout.macCardCornerRadius)
            // The card takes the largest size of its own shape that fits its room, so a short
            // window shrinks it from the height and a narrow one from the width. The drawing
            // sits over that size, so its own size never feeds back into the room it is scaled
            // to, and a new page draws at its scale from its first frame.
            Color.clear
                .frame(maxWidth: maxSize.width, maxHeight: maxSize.height)
                .aspectRatio(maxSize.width / maxSize.height, contentMode: .fit)
                .overlay {
                    GeometryReader { card in
                        let room = CGSize(
                            width: card.size.width - 2 * WalkthroughLayout.macCardPadding,
                            height: card.size.height - 2 * WalkthroughLayout.macCardPadding
                        )
                        let scale = WalkthroughLayout.macDrawingScale(room: room)
                        content
                            .frame(width: drawingSize.width, height: drawingSize.height)
                            .scaleEffect(scale)
                            .frame(width: card.size.width, height: card.size.height)
                    }
                }
                // The page's forward slide stays inside the card's edges.
                .clipShape(shape)
                .background(Palette.pageBackground, in: shape)
                .overlay { shape.strokeBorder(Palette.border) }
                .elevation(.float)
        }
    }
#endif
