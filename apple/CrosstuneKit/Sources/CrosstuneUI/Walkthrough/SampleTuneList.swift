import SwiftUI

/// The sample rows in a column that fills the illustration from the top, clipped at its
/// bottom edge and fading out toward it, so a long list reads as continuing past the drawing.
struct SampleTuneList<Rows: View>: View {
    @ViewBuilder let rows: Rows

    var body: some View {
        // An overlay takes its base's size, so the rows, at their own height, never push the
        // illustration taller than its frame; what does not fit is clipped.
        Color.clear
            .overlay(alignment: .top) {
                VStack(spacing: 0) { rows }
                    .fixedSize(horizontal: false, vertical: true)
            }
            .clipped()
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: WalkthroughLayout.listFadeHeight)
                }
            }
    }
}
