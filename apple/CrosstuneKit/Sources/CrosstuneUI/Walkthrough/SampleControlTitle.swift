import CrosstuneDesign
import SwiftUI

/// A control's title leading its line, in the secondary color, with its value trailing. At the
/// larger text sizes the value drops under the title rather than truncating.
struct SampleControlTitle<Value: View>: View {
    let title: String
    @ViewBuilder let value: Value

    @Environment(\.spacing) private var spacing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing(8)) {
                titleText
                Spacer(minLength: 0)
                value.fixedSize()
            }
            VStack(alignment: .leading, spacing: spacing(6)) {
                titleText
                value
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.platform(.footnote).weight(.semibold))
        .lineLimit(1)
    }

    private var titleText: some View {
        Text(title).foregroundStyle(.textSecondary).fixedSize()
    }
}
