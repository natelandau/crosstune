import CrosstuneDesign
import SwiftUI

/// The Details tab: the recording's details under any failure that practice would show, which
/// is out of sight while the tab shows.
struct RecordingDetailsTab: View {
    let practice: PracticeModel?
    let player: PlayerModel
    /// Why the page's last write did not land, or why the trim editor gave way.
    let notice: String?
    let rows: ScreenRows
    let detailRows: [AttributeColumnRow<RecordingAttributeID>]
    /// The recording's editable fields; nil until the page has made them.
    let fields: RecordingAttributeModel?
    /// Opens the recording's tune; nil, as for an unfiled recording, leaves Go to Tune out.
    let onGoToTune: (() -> Void)?

    var body: some View {
        let isCurrent = practice?.isCurrent == true
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let message = (isCurrent ? player.failure : nil) ?? notice ?? practice?.failure {
                    PlayerFailureText(message)
                }
                if let fields {
                    RecordingDetails(rows: rows, detailRows: detailRows, fields: fields, onGoToTune: onGoToTune)
                }
            }
            .recordingDetailsColumn()
        }
    }
}

extension View {
    /// Sets the recording's details in a column at a readable width, centered in the page, as
    /// the Details tab and the wide page's Details section both show them.
    func recordingDetailsColumn() -> some View {
        self
            #if os(macOS)
                .padding(MacStyle.pageMargin)
            #else
                .padding(16)
            #endif
            .frame(maxWidth: PageStyle.pageMaxWidth)
            .frame(maxWidth: .infinity)
    }
}
