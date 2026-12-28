import CrosstuneAnalytics
import Foundation
import Testing

@testable import CrosstuneUI

private let tuneID = "6f1c2a9e-7d3b-4e0a-9c1f-2b8d4a6e5c70"
private let listID = "3e8b1d7f-6a2c-4f9e-b0d4-1c5a7e9f2b06"
private let recordingID = "0b7e4f2a-3c1d-4a9b-8e6f-5d2c1b0a9f83"
private let linkID = "9d3a6c1e-2f4b-4b7a-a5c8-7e1f0d2b3c94"

@Test(arguments: [
    (AnalyticsEvent.tuneCreated(source: .catalog, fieldsSet: [.title], tuneID: tuneID), AppTipName?.some(.tuneActions)),
    (.importCompleted(source: .file, reader: .table, added: 12, merged: 0, skipped: 0, list: .none), .tuneActions),
    (.importCompleted(source: .file, reader: .table, added: 0, merged: 0, skipped: 3, list: .none), nil),
    (.tunesAddedToList(listID: listID, count: 1), .listOrder),
    (.listCreated(listID: listID, count: 2), .listOrder),
    (.listCreated(listID: listID, count: 0), nil),
    (.tuneArchived(tuneID: tuneID), .archivedTunes),
    (.tuneUnarchived(tuneID: tuneID), nil),
    (.bulkEditApplied(action: .archive, count: 2, fieldsChanged: nil, archived: true), .archivedTunes),
    (.bulkEditApplied(action: .archive, count: 2, fieldsChanged: nil, archived: false), nil),
    (.loopSet(recordingID: recordingID), nil),
    (.linkAdded(service: .youtube, via: .paste, linkID: linkID, tuneID: tuneID), .recordingActions),
    (.recordingSaved(seconds: 40, recordingID: recordingID, tuneID: tuneID), .recordingActions),
    (.recordingSaved(seconds: 40, recordingID: recordingID, tuneID: nil), nil),
    (.recordingFiled(from: .unfiled, origin: .recorded, recordingID: recordingID, tuneID: tuneID), .recordingActions),
    (.archiveRecordingSaved(source: .slipperyHill, recordingID: recordingID, tuneID: tuneID), .recordingActions),
    // Removing a row, even the last one, never brings the closed swipe tip back.
    (.recordingUnfiled(origin: .recorded, recordingID: recordingID), nil),
    (.linkRemoved(service: .youtube, linkID: linkID), nil),
])
func eachActionUnlocksItsTip(event: AnalyticsEvent, tip: AppTipName?) {
    #expect(TipEvents.tip(for: event) == tip)
}

@Test(arguments: [
    (AnalyticsEvent.tuneArchived(tuneID: tuneID), AppTipName?.some(.tuneActions)),
    (.listReordered(listID: listID), .listOrder),
    (.linkRemoved(service: .youtube, linkID: linkID), nil),
    (.loopSet(recordingID: recordingID), .loops),
    (.catalogFiltered(filter: .archived), .archivedTunes),
    (.catalogFiltered(filter: .key), nil),
    (.tuneCreated(source: .catalog, fieldsSet: [.title], tuneID: tuneID), nil),
    (.tuneStatusChanged(from: TuneStatus("learning")!, to: TuneStatus("known")!, tuneID: tuneID), .tuneDetails),
    (.tuneEdited(fieldsChanged: [.tuneType, .notes], tuneID: tuneID), .tuneDetails),
    (.tuneEdited(fieldsChanged: [.timeSignature], tuneID: tuneID), .tuneDetails),
    (.tuneEdited(fieldsChanged: [.genre], tuneID: tuneID), .tuneDetails),
    (.tuneEdited(fieldsChanged: [.tuning], tuneID: tuneID), .tuneDetails),
    (.tuneEdited(fieldsChanged: [.capo], tuneID: tuneID), .tuneDetails),
    (.tuneEdited(fieldsChanged: [.partStructure], tuneID: tuneID), nil),
    (.tuneEdited(fieldsChanged: [.isCrooked], tuneID: tuneID), nil),
    (.tuneEdited(fieldsChanged: [.notes], tuneID: tuneID), nil),
    // Only closing the swipe tip ends it.
    (.recordingUnfiled(origin: .recorded, recordingID: recordingID), nil),
])
func doingWhatATipTeachesEndsIt(event: AnalyticsEvent, tip: AppTipName?) {
    #expect(TipEvents.completedTip(for: event) == tip)
}

@Suite struct TipRuleTests {
    @Test(arguments: [
        (AppTipName.tuneActions, AppTips.noTip, true),
        (.tuneActions, AppTipName.tuneActions.rawValue, true),
        (.archivedTunes, AppTipName.tuneActions.rawValue, false),
        (.tuneDetails, AppTipName.loops.rawValue, false),
    ])
    func onlyOneTipIsOnScreenAtATime(tip: AppTipName, onScreen: String, canClaim: Bool) {
        #expect(AppTips.canClaim(tip, onScreen: onScreen) == canClaim)
    }

    @Test func aTipShownBeforeTheAppQuitEndsAtTheNextLaunch() throws {
        let suite = "tips-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        AppTips.recordShown(.tuneActions, in: defaults)
        AppTips.recordShown(.loops, in: defaults)
        AppTips.recordShown(.tuneActions, in: defaults)

        var ended: [AppTipName] = []
        AppTips.endShownTips(in: defaults) { ended.append($0) }

        #expect(Set(ended) == [.tuneActions, .loops])
        #expect(ended.count == 2)
    }
}
