import CrosstuneDesign
import SwiftUI

/// A value of a table that a press changes from a menu.
struct ValueMenu<Items: View>: View {
    let label: String
    let value: String
    /// False for a value that stands for none, which reads in the secondary color.
    var isSet = true
    /// How a screen reader says the value, when it differs.
    var spokenValue: String?
    /// Nil takes the room that the value needs.
    var width: CGFloat?
    @ViewBuilder let items: Items

    var body: some View {
        #if os(macOS)
            MacPullDown(label, value: value, spokenValue: spokenValue, isSet: isSet, kind: .value) { items }
                .labelsHidden()
                .frame(width: width, alignment: .leading)
                .contentMask()
        #else
            Menu {
                items
            } label: {
                HStack(spacing: 4) {
                    Text(value)
                        .foregroundStyle(Palette.color(isSet ? .textPrimary : .textSecondary))
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.up.chevron.down")
                        .imageScale(.small)
                        .foregroundStyle(Palette.textSecondary)
                }
                .frame(width: width, alignment: .leading)
                .frame(minHeight: minimumTapTarget)
                .contentShape(.rect)
            }
            .labelMenuAppearance(ring: .rounded)
            .accessibilityLabel(label)
            .accessibilityValue(spokenValue ?? value)
            .contentMask()
        #endif
    }
}
