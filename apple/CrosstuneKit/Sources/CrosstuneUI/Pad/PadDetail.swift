import CrosstuneDesign
import SwiftUI

/// The detail column: what the tab's path shows there, over the map of recordings where the tab
/// has one.
struct PadDetail: View {
    let detail: DetailPage
    /// The map of the Recordings tab. Nil on a tab with no map.
    var recordingsMap: RecordingsMapModel?
    /// Closes the recording page, back to the tune or the map under it.
    let onCloseRecording: @MainActor () -> Void
    /// Closes the tune, back to the map under it.
    var onCloseTune: @MainActor () -> Void = {}

    var body: some View {
        if let recordingsMap {
            RecordingsMapColumn(map: recordingsMap, hasPage: detail != .placeholder) { isOverMap in
                page(isOverMap: isOverMap)
            }
        } else {
            page(isOverMap: false)
        }
    }

    @ViewBuilder private func page(isOverMap: Bool) -> some View {
        switch detail {
        case .recording(let recordingID):
            RecordingPage(
                recordingID: recordingID, parent: RecordingPageParent(showsClose: true, leave: onCloseRecording))
        case .tune(let tuneID):
            TuneScreen(tuneID: tuneID, onClose: isOverMap ? onCloseTune : nil)
        case .placeholder:
            TuneDetailPlaceholder()
                .pageBackground()
        }
    }
}

/// The Settings detail column while no category is chosen.
struct SettingsDetailPlaceholder: View {
    static let title = "No setting selected"

    var body: some View {
        ContentUnavailableView(Self.title, systemImage: Destination.settings.systemImage)
    }
}

/// The Settings detail column's page.
struct SettingsDetail: View {
    let page: SettingsPage?

    var body: some View {
        if let page {
            SettingsPageScreen(page: page)
        } else {
            SettingsDetailPlaceholder()
                .pageBackground()
        }
    }
}
