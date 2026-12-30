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
                MenuValueLabel(value: value, isSet: isSet)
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

/// One of the values that a menu offers. A toggle, so the menu checks the current one. To choose that
/// one again also calls `choose`.
struct MenuChoice: View {
    let label: String
    let isChosen: Bool
    let choose: () -> Void

    init(_ label: String, isChosen: Bool, choose: @escaping () -> Void) {
        self.label = label
        self.isChosen = isChosen
        self.choose = choose
    }

    var body: some View {
        Toggle(
            label,
            isOn: Binding {
                isChosen
            } set: { _ in
                choose()
            }
        )
        // A menu inherits the switch style of a form around it, and disables an item with that style.
        .toggleStyle(.automatic)
    }
}

/// The current value of a menu, with the arrows that say it is one.
struct MenuValueLabel: View {
    let value: String
    /// As in ``ValueMenu/isSet``.
    let isSet: Bool

    private static let spacing: CGFloat = 4
    private static let arrows = "chevron.up.chevron.down"

    var body: some View {
        HStack(spacing: Self.spacing) {
            Text(value)
                .foregroundStyle(Palette.color(isSet ? .textPrimary : .textSecondary))
                .multilineTextAlignment(.leading)
            Image(systemName: Self.arrows)
                .fontWeight(.regular)
                .imageScale(.small)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
        }
    }

    #if os(iOS)
        /// The width that the widest of `values` needs on one line in the body font.
        static func width(ofWidest values: some Sequence<String>, traits: UITraitCollection) -> CGFloat {
            let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
            let text = values.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            let arrows = UIImage(
                systemName: Self.arrows, withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .small))
            // One point more, as SwiftUI can draw a text a little wider than UIKit measures it.
            return (text + spacing + (arrows?.size.width ?? font.pointSize)).rounded(.up) + 1
        }
    #endif
}
