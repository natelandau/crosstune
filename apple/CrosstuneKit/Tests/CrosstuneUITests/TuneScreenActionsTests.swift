import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

/// The shell's actions compare by the hosts that supplied them, so a host redrawing leaves the
/// screens that read them alone, while actions from different hosts never pass for each other.
@MainActor
struct TuneScreenActionsTests {
    @Test func actionsFromTheSameHostsAreEqual() {
        let outer = UUID()
        let inner = UUID()
        func build(_ tag: String) -> TuneScreenActions {
            TuneScreenActions()
                .supplied(by: outer) { $0.addLink = { _ in _ = tag } }
                .supplied(by: inner) { $0.readLyrics = { _ in _ = tag } }
        }
        #expect(build("first") == build("second"))
    }

    @Test func actionsFromAnotherHostDiffer() {
        let one = TuneScreenActions().supplied(by: UUID()) { $0.addLink = { _ in } }
        let other = TuneScreenActions().supplied(by: UUID()) { $0.addLink = { _ in } }
        #expect(one != other)
    }

    @Test func actionsHandedToTheInitializerEqualNoOthers() {
        #expect(TuneScreenActions(addLink: { _ in }) != TuneScreenActions(addLink: { _ in }))
        #expect(TuneScreenActions() == TuneScreenActions())
    }

    @Test func listSheetActionsCompareByTheirHost() {
        let host = UUID()
        #expect(
            ListSheetActions(source: host, name: { _ in }, pick: { _ in })
                == ListSheetActions(source: host, name: { _ in }, pick: { _ in }))
        #expect(ListSheetActions(name: { _ in }, pick: { _ in }) != ListSheetActions(name: { _ in }, pick: { _ in }))
    }
}

/// What a recording or link row on a tune's page offers: More's items, the context menu, and
/// Remove, which always asks first.
struct TuneRowMenuTests {
    private static let tuneID = "t1"

    private static func recording(_ id: String = "r1") -> TuneRecording {
        TuneRecording(
            recording: Recording(id: id, createdAt: noon, tuneID: tuneID, source: "microphone", addedAt: noon),
            file: nil)
    }

    private static func link(_ id: String = "l1") -> RecordingLink {
        RecordingLink(id: id, createdAt: noon, tuneID: tuneID, url: "https://youtu.be/x", provider: "youtube")
    }

    private static let recordingRow = TunePageRow.recording(recording(), pinned: false, heldBack: false)
    private static let pinnedRecording = TunePageRow.recording(recording(), pinned: true, heldBack: false)
    private static let lockedRecording = TunePageRow.recording(recording(), pinned: false, heldBack: true)
    private static let importableLink = TunePageRow.link(link(), pinned: false, addsToRecordings: true)
    private static let plainLink = TunePageRow.link(link(), pinned: false, addsToRecordings: false)
    private static let pinnedLink = TunePageRow.link(link(), pinned: true, addsToRecordings: true)

    /// More leaves out what does not apply: Add to Recordings and Copy Link on a recording, Add to
    /// Recordings on a link the server cannot save, and the pin on a pinned row or a recording the
    /// plan holds back.
    @Test(arguments: [
        (recordingRow, [TuneRowMenuItem.playFirstInLists, .share]),
        (pinnedRecording, [.share]),
        (lockedRecording, [.share]),
        (importableLink, [.playFirstInLists, .addToRecordings, .share, .copyLink]),
        (plainLink, [.playFirstInLists, .share, .copyLink]),
        (pinnedLink, [.addToRecordings, .share, .copyLink]),
    ])
    func moreOffersOnlyWhatAppliesToTheRow(row: TunePageRow, items: [TuneRowMenuItem]) {
        #expect(TuneRowMenu.items(for: row) == items)
    }

    /// The context menu holds More's items, with one pin item, then Remove last. The Mac's More,
    /// with no swipe beside it, ends with Remove too.
    @Test(arguments: [
        (recordingRow, [TuneRowMenuItem.playFirstInLists, .share, .remove]),
        (pinnedLink, [.addToRecordings, .share, .copyLink, .remove]),
        (lockedRecording, [.share, .remove]),
    ])
    func theContextMenuHoldsMoreWithRemoveLast(row: TunePageRow, items: [TuneRowMenuItem]) {
        #expect(TuneRowMenu.contextItems(for: row) == items)
    }

    /// The leading swipe pins the row. A pinned row and a recording the plan holds back have no
    /// pin to offer, but still swipe to Remove.
    @Test(arguments: [
        (recordingRow, TuneRowSwipe?.some(.playFirst)),
        (pinnedLink, nil),
        (lockedRecording, nil),
    ])
    func theLeadingSwipeOnlyPins(row: TunePageRow, swipe: TuneRowSwipe?) {
        #expect(TuneRowMenu.leadingSwipe(for: row) == swipe)
        #expect(TuneRowMenu.trailingSwipes == [.remove, .more])
    }

    /// Remove never acts from the swipe or the menu: it only asks, and the confirmation names the
    /// tune and differs by the kind of row.
    @Test func removeAsksFirstOnBothKindsOfRow() {
        for action in [Self.plainLink.removeAction, Self.recordingRow.removeAction] {
            #expect(action.asksFirst)
            #expect(action.swipeRole == nil)
        }
        let link = RemoveConfirmation(for: Self.plainLink, tuneTitle: "Soldier's Joy")
        let recording = RemoveConfirmation(for: Self.recordingRow, tuneTitle: "Soldier's Joy")
        #expect(link.title.contains("Soldier's Joy"))
        #expect(recording.title.contains("Soldier's Joy"))
        #expect(link != recording)
    }

    /// The page lists the tune's recordings, then its links, each marked pinned when it plays
    /// first, a held-back recording kept in the list, and a link marked when it can be saved.
    @Test func listsRecordingsThenLinksWithTheirPinAndState() {
        let recordings = [Self.recording("r1"), Self.recording("r2")]
        var userTune = UserTune(createdAt: noon, tuneID: Self.tuneID, status: "learning")
        userTune.playRecordingID = "r2"
        let detail = TuneDetail(
            tune: Tune(id: Self.tuneID, createdAt: noon, title: "Jam"), userTune: userTune,
            links: [Self.link()], recordings: recordings)
        #expect(
            TunePageRow.rows(for: detail, heldBack: { $0 == "r1" })
                == [
                    .recording(recordings[0], pinned: false, heldBack: true),
                    .recording(recordings[1], pinned: true, heldBack: false),
                    .link(Self.link(), pinned: false, addsToRecordings: false),
                ])
    }
}
