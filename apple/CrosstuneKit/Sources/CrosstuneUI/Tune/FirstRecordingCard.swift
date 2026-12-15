import CrosstuneAuth
import CrosstuneDesign
import CrosstuneSync
import SwiftUI

/// An empty Recordings section's start card, the one way to add while there is nothing in it:
/// record, link a recording the musician has, paste a link, or search online. Search goes where
/// the add menu's Search goes, and refuses on tap while it needs a connection.
struct FirstRecordingCard: View {
    static let title = "Add the first recording"
    static let hint = "Record it, add one you have, or find one online."
    static let record = RecordControl.shortLabel
    static let linkRecording = LinkRecordingText.item
    static let pasteLink = LinkSheet.pasteTitle
    /// Generic, whatever services the musician searches.
    static let searchOnline = "Search Online"

    let model: TuneModel
    let detail: TuneDetail

    @Environment(\.tuneScreenActions) private var actions
    @Environment(\.openURL) private var openURL
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @State private var find = FindPress()

    enum Action: Hashable {
        case record, linkRecording, pasteLink, find
    }

    /// The card's 2 by 2 grid in reading order: each button only where it can act. A card too
    /// narrow for the grid's labels lists the buttons in this order in one column.
    nonisolated static func slots(record: Bool, linkRecording: Bool, pasteLink: Bool, find: Bool) -> [Action?] {
        [
            record ? .record : nil, linkRecording ? .linkRecording : nil, pasteLink ? .pasteLink : nil,
            find ? .find : nil,
        ]
    }

    /// Whether Find has been pressed since the connection last changed, so its reason shows only
    /// for a press the connection refused, and goes once the connection comes or goes.
    @MainActor struct FindPress {
        private var pressed = false

        mutating func press() { pressed = true }

        mutating func connectionChanged() { pressed = false }

        func refusal(offline: Bool) -> String? {
            pressed && offline ? FindRecordingsModel.searchNeedsConnection : nil
        }
    }

    var body: some View {
        let offline = session?.isOffline ?? false
        let entry = FindRecordingsEntry(providers: detail.searchProviders)
        let slots = Self.slots(
            record: actions.record != nil, linkRecording: actions.linkRecording != nil,
            pasteLink: actions.addLink != nil,
            find: !entry.isDisabled(sheetAvailable: actions.findRecordings != nil))
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title)
                    .font(PageStyle.body.weight(.semibold))
                Text(Self.hint)
                    .font(PageStyle.secondary)
                    .foregroundStyle(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if slots.contains(where: { $0 != nil }) {
                // One column once a label no longer fits on one line in the grid, as at large text.
                ViewThatFits(in: .horizontal) {
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach([0, 2], id: \.self) { row in
                            GridRow {
                                ForEach([row, row + 1], id: \.self) { index in
                                    if let action = slots[index] {
                                        button(action, entry: entry, offline: offline)
                                    } else {
                                        Color.clear.frame(width: 0, height: 0)
                                    }
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(slots.compactMap(\.self), id: \.self) { action in
                            button(action, entry: entry, offline: offline)
                        }
                    }
                }
            }
            if let refusal = find.refusal(offline: offline) {
                FailureText(refusal)
            }
        }
        .padding(PageStyle.startCardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
            RoundedRectangle(cornerRadius: PageStyle.surfaceRadius)
                .strokeBorder(Palette.borderStrong, style: PageStyle.dashedOutline)
        }
        .onChange(of: offline) { find.connectionChanged() }
    }

    @ViewBuilder private func button(_ action: Action, entry: FindRecordingsEntry, offline: Bool) -> some View {
        switch action {
        case .record:
            Button {
                actions.record?(detail.tune.id)
            } label: {
                Label {
                    Text(Self.record)
                } icon: {
                    RecordDot()
                }
            }
            .buttonStyle(.tinted)
        case .linkRecording:
            Button(Self.linkRecording) {
                actions.linkRecording?(model.linkRecordingRequest(for: detail))
            }
            .buttonStyle(.tinted)
            .takesFocusAfterLinkRecording(model, as: .startCard)
        case .pasteLink:
            Button(Self.pasteLink) { actions.addLink?(detail.tune.id) }
                .buttonStyle(.tinted)
        case .find:
            Button(Self.searchOnline) {
                find.press()
                model.findRecordings(
                    entry, for: detail, offline: offline,
                    search: FindRecordingsModel.search(engine: engine, session: session),
                    openSheet: actions.findRecordings,
                    open: { openURL($0) })
            }
            .buttonStyle(.tinted)
        }
    }
}
