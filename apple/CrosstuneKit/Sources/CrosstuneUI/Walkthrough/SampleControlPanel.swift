import CrosstuneDesign
import SwiftUI

/// The panel a piece sits on inside the tune's card, such as a practice control, a tile, or a
/// recording's row. It takes the card's full width.
struct SampleControlPanel: ViewModifier {
    @Environment(\.spacing) private var spacing

    func body(content: Content) -> some View {
        content
            .padding(spacing(12))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { SampleCardPanel() }
    }
}
