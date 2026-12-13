import CrosstuneCommands
import CrosstuneStore
import SwiftUI

/// A recording or link on a tune's page. The page lists both kinds in one list, with the same
/// swipes and menus on each.
enum TunePageRow: Hashable, Identifiable {
    /// `heldBack` while the plan holds the recording back, which leaves out the pin, as the
    /// recording's own page does.
    case recording(TuneRecording, pinned: Bool, heldBack: Bool)
    /// `addsToRecordings` when the server can save the link's audio as a recording.
    case link(RecordingLink, pinned: Bool, addsToRecordings: Bool)

    var id: String { sourceKey.key }

    /// The row's key among the tune page's sources, which the player names the playing row by.
    var sourceKey: TuneSourceKey {
        switch self {
        case .recording(let entry, _, _): .recording(id: entry.id)
        case .link(let link, _, _): .link(id: link.id)
        }
    }

    /// Whether the tune plays this row first in lists.
    var isPinned: Bool {
        switch self {
        case .recording(_, let pinned, _), .link(_, let pinned, _): pinned
        }
    }

    /// Whether the row offers a pin: it is not pinned already, and not a recording the plan holds
    /// back. A pinned row offers no unpin; the musician pins another row instead.
    var offersPin: Bool {
        if isPinned { return false }
        if case .recording(_, _, heldBack: true) = self { return false }
        return true
    }

    /// The row's Remove: a recording leaves the tune and stays in Recordings, a link is deleted.
    var removeAction: RowAction {
        switch self {
        case .recording: .remove
        case .link: .removeLink
        }
    }

    /// What pinning the row writes as its tune's play source.
    var pin: PlaySourcePin {
        switch self {
        case .recording(let entry, _, _): .recording(id: entry.id)
        case .link(let link, _, _): .link(id: link.id)
        }
    }

    /// The tune's recordings, then its links, in the order the page lists them. `heldBack` says
    /// which recordings the plan holds back.
    static func rows(for detail: TuneDetail, heldBack: (String) -> Bool) -> [TunePageRow] {
        let recordings = detail.recordings.map(\.recording)
        let recordingRows = detail.recordings.map { entry in
            TunePageRow.recording(
                entry, pinned: detail.userTune.playRecordingID == entry.id, heldBack: heldBack(entry.id))
        }
        let linkRows = detail.links.map { link in
            TunePageRow.link(
                link, pinned: detail.userTune.playLinkID == link.id,
                addsToRecordings: canAddToRecordings(link: link, recordings: recordings))
        }
        return recordingRows + linkRows
    }
}

/// An action on a recording or link row, in its swipes, its More menu, and its context menu.
enum TuneRowMenuItem: Hashable {
    /// The leading swipe's pin.
    case playFirst
    /// More's pin.
    case playFirstInLists
    case addToRecordings
    case share
    case copyLink
    /// Opens the row's More menu, from the trailing swipe.
    case more
    /// Asks before it takes the row off the tune.
    case remove

    var label: String {
        switch self {
        case .playFirst: PlaySourceText.playFirst
        case .playFirstInLists: PlaySourceText.playFirstInLists
        case .addToRecordings: TuneScreen.addToRecordings
        case .share: RecordingExportText.share
        case .copyLink: TunePageRowText.copyLink
        case .more: RowAction.more.title
        case .remove: RowActionText.remove
        }
    }

    /// The item's glyph on `row`, whose kind decides Remove's.
    func systemImage(on row: TunePageRow) -> String {
        switch self {
        case .playFirst, .playFirstInLists: RowAction.playFirst.systemImage
        case .addToRecordings: "square.and.arrow.down"
        case .share: "square.and.arrow.up"
        case .copyLink: "link"
        case .more: RowAction.more.systemImage
        case .remove: row.removeAction.systemImage
        }
    }
}

/// A swipe on a recording or link row: the menu item it performs, drawn as its row action.
enum TuneRowSwipe: Hashable {
    case playFirst
    case remove
    case more

    var item: TuneRowMenuItem {
        switch self {
        case .playFirst: .playFirst
        case .remove: .remove
        case .more: .more
        }
    }

    /// The swipe's word, glyph, and fill on `row`.
    func action(on row: TunePageRow) -> RowAction {
        switch self {
        case .playFirst: .playFirst
        case .remove: row.removeAction
        case .more: .more
        }
    }
}

/// Which actions a recording or link row offers, and where.
enum TuneRowMenu {
    /// More's items: Play First in Lists, Add to Recordings, Share, and Copy Link, leaving out what
    /// does not apply to `row`.
    static func items(for row: TunePageRow) -> [TuneRowMenuItem] {
        var items: [TuneRowMenuItem] = row.offersPin ? [.playFirstInLists] : []
        if case .link(_, _, addsToRecordings: true) = row { items.append(.addToRecordings) }
        items.append(.share)
        if case .link = row { items.append(.copyLink) }
        return items
    }

    /// The context menu, from a press and hold or a right-click, and the Mac's More beside a row,
    /// which has no swipe: More's items, then Remove last. The swipe's short Play First is the
    /// same pin as More's, so the menu offers one.
    static func contextItems(for row: TunePageRow) -> [TuneRowMenuItem] {
        items(for: row) + [.remove]
    }

    /// The swipe to the right: the pin. Nil for a row that offers none.
    static func leadingSwipe(for row: TunePageRow) -> TuneRowSwipe? {
        row.offersPin ? .playFirst : nil
    }

    /// The swipe to the left, which every row offers, a locked recording too.
    static let trailingSwipes: [TuneRowSwipe] = [.remove, .more]
}

/// The question Remove asks before it takes a row off its tune.
struct RemoveConfirmation: Equatable {
    let title: String
    let message: String
    /// The confirm button, which alone removes the row.
    let button: String

    init(for row: TunePageRow, tuneTitle: String) {
        switch row {
        case .link:
            title = TunePageRowText.removeLinkTitle(tuneTitle)
            message = TunePageRowText.removeLinkMessage
            button = TunePageRowText.removeLink
        case .recording:
            title = TunePageRowText.removeRecordingTitle(tuneTitle)
            message = TunePageRowText.removeRecordingMessage
            button = RecordingRowActions.removeFromTune
        }
    }
}

/// Words the recording and link rows on a tune's page show.
public enum TunePageRowText {
    public static let copyLink = "Copy Link"
    /// The notice Copy Link shows, since nothing else on screen changes.
    public static let linkCopied = "Link Copied"
    public static let removeLink = "Remove Link"
    public static let removeLinkMessage = "It is removed from every device."
    public static let removeRecordingMessage = "It stays in Recordings."

    public static func removeLinkTitle(_ tune: String) -> String { "Remove this link from \"\(tune)\"?" }
    public static func removeRecordingTitle(_ tune: String) -> String { "Remove this recording from \"\(tune)\"?" }
}

/// The system pasteboard did not take a copy.
struct PasteboardCopyError: Error, CustomStringConvertible {
    let text: String

    var description: String { "The pasteboard did not take \(text); expected it to hold the copied text" }
}

/// Puts `text` on the system pasteboard, so a copy can say it landed.
/// - Throws: ``PasteboardCopyError`` when the pasteboard does not take it.
@MainActor func copyToPasteboard(_ text: String) throws {
    #if os(macOS)
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(text, forType: .string) else { throw PasteboardCopyError(text: text) }
    #else
        // The change count, since reading the string back could ask the musician for paste access.
        let before = UIPasteboard.general.changeCount
        UIPasteboard.general.string = text
        guard UIPasteboard.general.changeCount != before else { throw PasteboardCopyError(text: text) }
    #endif
}
