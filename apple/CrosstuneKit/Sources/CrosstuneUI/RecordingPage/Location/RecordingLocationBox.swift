import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import SwiftUI

/// The recording's place in one outlined box: the map of the spot, then the place name and
/// address with a chevron, left out when the place has neither. A tap anywhere on the box opens the location editor.
struct RecordingLocationBox: View {
    /// Nil for a place with a name and no point, which shows no map.
    let point: Coordinate?
    let name: String?
    /// The saved location's address, when it adds to the name.
    let address: String?
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            AttributesGroup(outlined: true) {
                // One child, so the group draws no hairline between the map and the text.
                VStack(alignment: .leading, spacing: 0) {
                    if let point {
                        LocationMap(coordinate: point, accuracyM: point.accuracyM)
                            // A hosted map view takes touches before the button sees them.
                            .allowsHitTesting(false)
                    }
                    if name != nil || address != nil {
                        textRow
                    }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: PageStyle.attributesCardRadius))
        }
        .labelMenuAppearance(ring: .surface)
        .accessibilityLabel(
            [name, address].compactMap { $0 }.joined(separator: ", ").nilIfBlank ?? RecordingPageCopy.location)
    }

    private var textRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                if let name {
                    Text(name)
                        .contentMask()
                        .font(PageStyle.body)
                        .foregroundStyle(.textPrimary)
                }
                if let address {
                    Text(address)
                        .contentMask()
                        .font(PageStyle.secondary)
                        .foregroundStyle(.textSecondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .imageScale(.small)
                .foregroundStyle(.textSecondary)
                .accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, PageStyle.attributesCardInset)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: PageStyle.attributeRowHeight, alignment: .leading)
    }
}
