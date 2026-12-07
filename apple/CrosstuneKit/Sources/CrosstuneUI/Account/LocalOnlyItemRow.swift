import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// One item of ``LocalOnlyItemList``: its name, and a recording's length when known.
struct LocalOnlyItemRow: View {
    let item: LocalOnlyItem

    @Environment(\.spacing) private var spacing
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            // The person reads these names before a delete, so at the largest text sizes they
            // wrap rather than clip.
            Text(LocalOnlyItemList.title(of: item))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .truncationMode(.tail)
            Spacer(minLength: spacing(12))
            if let duration = RecordingText.duration(milliseconds: item.durationMs) {
                Text(duration)
                    .monospacedDigit()
                    .foregroundStyle(.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
