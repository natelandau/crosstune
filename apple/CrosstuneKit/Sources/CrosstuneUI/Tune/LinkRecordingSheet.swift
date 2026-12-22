import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// Links the musician's recordings to one tune from its page, several in one visit, and asks
/// before moving one off another tune. Its presenter holds `model`, so it can close the model
/// once the sheet has gone.
struct LinkRecordingSheet: View {
    let model: LinkRecordingPickerModel
    /// The plain per-file upload cap, so a recording too large to upload says it must be split,
    /// as on the tune page.
    let uploadLimits: StorageUsage?

    var body: some View {
        PickerSheet(
            title: LinkRecordingText.title, searchPrompt: RecordingsListText.search, selection: .many, model: model
        ) { model, action in
            LinkRecordingPickerRows(model: model, action: action, uploadLimits: uploadLimits)
        } question: { model, action in
            MoveQuestion(model: model, action: action)
        }
    }
}

/// The picker's two groups, each under its heading.
private struct LinkRecordingPickerRows: View {
    let model: LinkRecordingPickerModel
    let action: PickerRowAction
    let uploadLimits: StorageUsage?

    var body: some View {
        if let groups = model.groups {
            LinkRecordingPickerGroup(
                heading: LinkRecordingText.notLinked, rows: groups.notLinked, uploadLimits: uploadLimits, pick: pick)
            LinkRecordingPickerGroup(
                heading: LinkRecordingText.otherTunes, rows: groups.otherTunes, uploadLimits: uploadLimits, pick: pick)
        }
    }

    private func pick(_ row: LinkRecordingRow) {
        switch model.step(for: row) {
        case .link, .undo: action { await model.perform(row) }
        case .askToMove: model.pendingMove = row
        case .busy: break
        }
    }
}

/// One of the picker's groups under its heading, left out when it has no rows.
private struct LinkRecordingPickerGroup: View {
    let heading: String
    let rows: [LinkRecordingRow]
    let uploadLimits: StorageUsage?
    let pick: @MainActor (LinkRecordingRow) -> Void

    var body: some View {
        if !rows.isEmpty {
            PickerSection(heading: heading) {
                ForEach(rows) { row in
                    LinkRecordingPickerRow(row: row, uploadLimits: uploadLimits) { pick(row) }
                }
            }
        }
    }
}

/// Asks before moving a recording off another tune, for a row's press or for Return on a lone
/// match.
private struct MoveQuestion: ViewModifier {
    @Bindable var model: LinkRecordingPickerModel
    let action: PickerRowAction

    func body(content: Content) -> some View {
        content
            .coversShell(model.pendingMove != nil)
            // An alert, not a confirmation dialog: on iPhone and iPad a dialog shows as a popover
            // with no Cancel.
            .alertWithDefaultButton { presenter in
                presenter.alert(LinkRecordingText.moveTitle(model.tuneTitle), item: $model.pendingMove) { asked in
                    // The pick runs at Move, so its haptic and refocus answer the musician's choice.
                    Button(LinkRecordingText.move) { action { await model.perform(asked) } }
                        .keyboardShortcut(.defaultAction)
                    Button(TuneFormSheet.cancel, role: .cancel) { action.refocusSearch() }
                } message: { asked in
                    Text(LinkRecordingText.moveMessage(asked.origin.tuneTitle ?? ""))
                        .contentMask()
                }
            }
    }
}

/// One recording in the Link Recording picker: its play control first, with its own press, then
/// the recording row's lines, then the pick glyph. A press anywhere but the control picks.
struct LinkRecordingPickerRow: View {
    static let linkAction = "Link"
    static let removeAction = "Remove"
    /// The groups list newest added first, so the meta line shows the date added, as the
    /// Recordings tab does in its default sort.
    private static let sort = RecordingSortChoice.default.sort

    let row: LinkRecordingRow
    let uploadLimits: StorageUsage?
    let pick: @MainActor () -> Void

    private var rowState = RecordingRowState()

    /// What the row's leading control does. A tap beside it picks the row, so it never retries a
    /// stuck upload, as selection on the Recordings tab never does, and never offers the plan.
    static func controlForPickerRow(_ content: RecordingRowContent) -> RecordingRowContent.Tap? {
        switch content.tap {
        case .play: .play
        case .close: .close
        case .download: .download
        case .retry, .premium, nil: nil
        }
    }

    var body: some View {
        let view = row.view
        let isCurrent = rowState.player?.holds(.recording, id: view.id) ?? false
        // The title never names a tune, so a row on another tune never reads like one named for it.
        let content = rowState.content(
            for: view, uploadLimits: uploadLimits, tuneNamedAbove: true, sort: Self.sort)
        let fade = content.isDimmed ? MediaRow.dimmedOpacity : 1
        PickerRow(
            name: pickName(content), state: row.isAdded ? .taken : .open, selection: .many, press: pick
        ) {
            PlayingRowClock(isCurrent: isCurrent) {
                LinkRecordingPickerRowLines(
                    content: content, siteLine: siteLine, tuneLine: tuneLine, isCurrent: isCurrent, fade: fade)
            }
        } leadingControl: {
            LinkRecordingPickerRowControl(content: content, press: controlPress(content))
                .opacity(fade)
        }
        .environment(\.rowGlyphBase, PageStyle.mediaRowGlyphSize)
    }

    /// The site an imported recording came from.
    private var siteLine: String? {
        RecordingText.originLabel(row.view.recording.origin)
    }

    /// "Linked to Sally Ann" for a row on another tune, "Moved from Sally Ann" once moved here.
    private var tuneLine: String? {
        guard let title = row.origin.tuneTitle else { return nil }
        return row.isAdded ? LinkRecordingText.movedFrom(title) : LinkRecordingText.linkedTo(title)
    }

    /// The pick's spoken name: the action, then the whole row, as the tune pickers say it.
    private func pickName(_ content: RecordingRowContent) -> String {
        let details = [content.meta, siteLine, tuneLine, content.notice, content.error, content.lockedLabel]
            .compactMap(\.self)
        return MediaRow.accessibilityName(
            actionLabel: row.isAdded ? Self.removeAction : Self.linkAction, title: content.title, details: details)
    }

    /// What a press on the leading control does, or nil when the control is inert.
    private func controlPress(_ content: RecordingRowContent) -> (() -> Void)? {
        let (view, player, transfers, offline) = (row.view, rowState.player, rowState.transfers, rowState.isOffline)
        return Self.controlForPickerRow(content).map { tap in
            {
                RecordingRowState.playStopOrDownload(
                    tap, view: view, player: player, offline: offline, source: .recordings,
                    download: { await transfers?.download($0) })
            }
        }
    }
}

/// A Link Recording row's lines, with the title in the accent and the time counting up while the
/// player is on it, as on the Recordings tab. The site and tune lines are plain text, since a
/// press on the row picks it.
private struct LinkRecordingPickerRowLines: View {
    let content: RecordingRowContent
    /// The site an imported recording came from.
    let siteLine: String?
    /// The tune the recording is linked to or was moved from.
    let tuneLine: String?
    let isCurrent: Bool
    let fade: Double

    var body: some View {
        MediaRowLines(
            title: content.title, metaParts: content.metaParts, notice: content.notice, error: content.error,
            fade: fade,
            isCurrent: isCurrent
        ) {
            if let siteLine {
                Text(siteLine)
                    .font(.platform(.footnote))
                    .foregroundStyle(.textSecondary)
                    .opacity(fade)
            }
            if let tuneLine {
                HStack(alignment: .firstTextBaseline, spacing: MediaRow.lineGlyphSpacing) {
                    Image(systemName: "link")
                        .imageScale(.small)
                    Text(tuneLine)
                        .contentMask()
                        .multilineTextAlignment(.leading)
                }
                .font(.platform(.footnote))
                .foregroundStyle(.textSecondary)
                .opacity(fade)
            }
        }
    }
}

/// A Link Recording row's leading control: play, stop, or download with its own press, the
/// download's ring, or an empty slot that keeps the lines on their neighbors' edge. Never picks
/// the row.
private struct LinkRecordingPickerRowControl: View {
    let content: RecordingRowContent
    let press: (() -> Void)?

    var body: some View {
        MediaSlotControl(glyph: content.glyph, title: content.title, name: name, action: press) {
            RowActionSlot.empty(holdingGlyphHeight: false)
        }
    }

    private var name: String? {
        content.actionLabel.map { MediaRow.accessibilityName(actionLabel: $0, title: content.title, details: []) }
    }
}
