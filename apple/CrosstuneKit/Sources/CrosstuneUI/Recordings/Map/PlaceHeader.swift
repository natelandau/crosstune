import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// The name of an open place over its recordings, with its address, its count, and a button that
/// closes it.
struct PlaceHeader: View {
    let place: PlaceOfRecordings
    /// Off where the rows under it have a header of their own with the count.
    var showsCount = true
    let isFocused: AccessibilityFocusState<Bool>.Binding
    let onClose: @MainActor () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name ?? StatsCopy.unnamedPlace)
                    .contentMask()
                    .font(PageStyle.sectionHeading)
                    .foregroundStyle(Palette.textPrimary)
                // A location with no name of its own is saved under its address.
                if let address = place.address, address != place.name {
                    Text(address)
                        .contentMask()
                        .font(PageStyle.secondary)
                        .foregroundStyle(Palette.textSecondary)
                }
                if showsCount {
                    Text(StatsCopy.countRecordings(place.recordingIDs.count))
                        .font(PageStyle.secondary)
                        .foregroundStyle(Palette.textSecondary)
                        .monospacedDigit()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused(isFocused)
            Button(SheetCloseButton.close, systemImage: "xmark", action: onClose)
                .labelStyle(.iconOnly)
                .buttonStyle(.icon(.circled))
                #if os(macOS)
                    .help(SheetCloseButton.close)
                #endif
        }
    }
}
