import CrosstuneDesign
import SwiftUI

/// The page-colored panel a piece of the walkthrough's tune card sits on, such as its links or a tile.
struct SampleCardPanel: View {
    var body: some View {
        RoundedRectangle(cornerRadius: WalkthroughLayout.cardPanelCornerRadius)
            .fill(Palette.pageBackground)
    }
}
