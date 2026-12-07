import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// The recordings and scans on this device, by name and length, for a screen that is about to
/// remove them. Every screen that lists them before a delete uses it, so they read the same.
struct LocalOnlyItemList: View {
    let items: [LocalOnlyItem]

    @Environment(\.spacing) private var spacing

    /// The name the app gives the item elsewhere: its own name or its tune's title, else, for a
    /// recording, the day it was added.
    static func title(of item: LocalOnlyItem) -> String {
        guard item.title.isEmpty else { return item.title }
        let day = RecordingText.addedDay(item.addedAt)
        return item.kind == .recording ? "\(RecordingText.recording), \(day)" : day
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing(8)) {
            ForEach(items) { LocalOnlyItemRow(item: $0) }
        }
        .padding(PageStyle.startCardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: .rect(cornerRadius: PageStyle.surfaceRadius))
    }
}
