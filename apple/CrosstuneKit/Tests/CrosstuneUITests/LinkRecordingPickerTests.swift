import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneUI

private let thisTuneID = "forked-deer"
private let sallyAnn = (id: "sally-ann", title: "Sally Ann")
private let fromSally = LinkRecordingOrigin.otherTune(title: sallyAnn.title)

/// A view added `minutes` after noon. `tune` files it; `staleTuneID` names a tune that is gone.
private func groupedView(
    _ id: String, minutes: Int64, tune: (id: String, title: String)? = nil, staleTuneID: String? = nil,
    label: String? = nil, place: String? = nil
) -> RecordingView {
    RecordingView(
        recording: Recording(
            id: id, tuneID: tune?.id ?? staleTuneID, source: "microphone",
            addedAt: Timestamp(milliseconds: noon.milliseconds + minutes * 60_000), label: label, state: "ready",
            placeName: place),
        file: nil, tuneID: tune?.id, tuneTitle: tune?.title)
}

private let forkedDeer = (id: thisTuneID, title: "Forked Deer")

struct LinkRecordingGroupingCase: Sendable, CustomTestStringConvertible {
    let rule: String
    let views: [RecordingView]
    var query = ""
    /// Recordings whose link started this visit, with the group each showed in.
    var listed: [String: LinkRecordingOrigin] = [:]
    var added: Set<String> = []
    /// "id" for a row, "id@Tune" for one from another tune, with "+" once added this visit.
    let notLinked: [String]
    let otherTunes: [String]

    var testDescription: String { rule }
}

private func summary(_ row: LinkRecordingRow) -> String {
    let tune: String
    switch row.origin {
    case .unfiled: tune = ""
    case .otherTune(let title): tune = "@\(title)"
    }
    return "\(row.id)\(tune)\(row.isAdded ? "+" : "")"
}

struct LinkRecordingGroupingTests {
    @Test(arguments: [
        LinkRecordingGroupingCase(
            rule: "leaves out this tune's recordings",
            views: [groupedView("mine", minutes: 1, tune: forkedDeer), groupedView("loose", minutes: 2)],
            notLinked: ["loose"], otherTunes: []),
        LinkRecordingGroupingCase(
            rule: "puts unfiled recordings and those of a deleted tune under Not Linked",
            views: [groupedView("loose", minutes: 2), groupedView("orphan", minutes: 1, staleTuneID: "gone")],
            notLinked: ["loose", "orphan"], otherTunes: []),
        LinkRecordingGroupingCase(
            rule: "puts another tune's recordings under Linked to Other Tunes with that tune's title",
            views: [groupedView("sally", minutes: 1, tune: sallyAnn)],
            notLinked: [], otherTunes: ["sally@Sally Ann"]),
        LinkRecordingGroupingCase(
            rule: "keeps a recording added this visit in the group it came from, marked added",
            views: [
                groupedView("linked", minutes: 3, tune: forkedDeer), groupedView("moved", minutes: 2, tune: forkedDeer),
                groupedView("mine", minutes: 1, tune: forkedDeer),
            ],
            listed: ["linked": .unfiled, "moved": fromSally], added: ["linked", "moved"],
            notLinked: ["linked+"], otherTunes: ["moved@Sally Ann+"]),
        LinkRecordingGroupingCase(
            rule: "keeps a recording in place, unchecked, while its link runs and the store already has it here",
            views: [groupedView("linking", minutes: 2, tune: forkedDeer)],
            listed: ["linking": .unfiled],
            notLinked: ["linking"], otherTunes: []),
        LinkRecordingGroupingCase(
            rule: "keeps a recording undone this visit in place, unchecked, while the store still has it here",
            views: [groupedView("moved", minutes: 2, tune: forkedDeer)],
            listed: ["moved": fromSally],
            notLinked: [], otherTunes: ["moved@Sally Ann"]),
        LinkRecordingGroupingCase(
            rule: "keeps a checked recording in place while the store still has it on its old tune",
            views: [groupedView("moved", minutes: 2, tune: sallyAnn)],
            listed: ["moved": fromSally], added: ["moved"],
            notLinked: [], otherTunes: ["moved@Sally Ann+"]),
        LinkRecordingGroupingCase(
            rule: "puts a move undone to a deleted tune under Not Linked",
            views: [groupedView("moved", minutes: 2, staleTuneID: sallyAnn.id)],
            listed: ["moved": fromSally],
            notLinked: ["moved"], otherTunes: []),
        LinkRecordingGroupingCase(
            rule: "orders each group newest added first, ties by id",
            views: [
                groupedView("a", minutes: 1), groupedView("c", minutes: 5), groupedView("b", minutes: 5),
                groupedView("x", minutes: 1, tune: sallyAnn), groupedView("y", minutes: 9, tune: sallyAnn),
            ],
            notLinked: ["c", "b", "a"], otherTunes: ["y@Sally Ann", "x@Sally Ann"]),
        LinkRecordingGroupingCase(
            rule: "matches a search by label and by place",
            views: [
                groupedView("labeled", minutes: 3, label: "Porch jam"),
                groupedView("placed", minutes: 2, place: "Floyd Country Store"), groupedView("other", minutes: 1),
            ],
            query: "floyd", notLinked: ["placed"], otherTunes: []),
        LinkRecordingGroupingCase(
            rule: "matches a search by the other tune's title, also after a move this visit",
            views: [
                groupedView("moved", minutes: 3, tune: forkedDeer), groupedView("sally", minutes: 2, tune: sallyAnn),
                groupedView("loose", minutes: 1),
            ],
            query: "sally", listed: ["moved": fromSally], added: ["moved"],
            notLinked: [], otherTunes: ["moved@Sally Ann+", "sally@Sally Ann"]),
        LinkRecordingGroupingCase(
            rule: "never matches a row added this visit by this tune's title",
            views: [
                groupedView("linked", minutes: 2, tune: forkedDeer), groupedView("moved", minutes: 1, tune: forkedDeer),
            ],
            query: "forked", listed: ["linked": .unfiled, "moved": fromSally], added: ["linked", "moved"],
            notLinked: [], otherTunes: []),
        LinkRecordingGroupingCase(
            rule: "keeps every row for a blank query",
            views: [groupedView("loose", minutes: 2), groupedView("sally", minutes: 1, tune: sallyAnn)],
            query: "  ", notLinked: ["loose"], otherTunes: ["sally@Sally Ann"]),
    ])
    func groupsTheRecordingsNotOnThisTune(_ example: LinkRecordingGroupingCase) {
        let groups = LinkRecordingGrouping.groups(
            example.views, tuneID: thisTuneID, query: example.query, listed: example.listed, added: example.added)
        #expect(groups.notLinked.map(summary) == example.notLinked)
        #expect(groups.otherTunes.map(summary) == example.otherTunes)
    }
}

/// A recording row's state, for the picker row's leading control.
enum PickerRowControlCase: String, CaseIterable, Sendable {
    case onThisDevice, loaded, notOnThisDevice, downloading, stuck, overFreeLimit

    var content: RecordingRowContent {
        let ready = Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready")
        let held = RecordingFile(id: "r1", localState: .downloaded, fileName: "r1.m4a")
        return switch self {
        case .onThisDevice: RecordingRowContent(recording: ready, file: held, uploadLimits: nil, tuneTitle: nil)
        case .loaded:
            RecordingRowContent(recording: ready, file: held, uploadLimits: nil, tuneTitle: nil, loaded: true)
        case .notOnThisDevice: RecordingRowContent(recording: ready, file: nil, uploadLimits: nil, tuneTitle: nil)
        case .downloading:
            RecordingRowContent(recording: ready, file: nil, uploadLimits: nil, tuneTitle: nil, downloading: true)
        case .stuck:
            RecordingRowContent(
                recording: Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "failed"),
                file: nil, uploadLimits: nil, tuneTitle: nil)
        case .overFreeLimit:
            RecordingRowContent(
                recording: ready, file: held, uploadLimits: nil, tuneTitle: nil, playing: .from([ready], limit: 0))
        }
    }

    /// What the picker row's leading control does: it plays, stops, or downloads, and never
    /// retries or offers the plan, since a tap beside it picks the row.
    var control: RecordingRowContent.Tap? {
        switch self {
        case .onThisDevice: .play
        case .loaded: .close
        case .notOnThisDevice: .download
        case .downloading, .stuck, .overFreeLimit: nil
        }
    }
}

@MainActor
@Suite struct LinkRecordingPickerTests {
    private let root = TemporaryRoot()
    private let sink = RecordingAnalyticsSink()

    private struct Seeded {
        let store: CrosstuneStore
        let thisTune: String
        let otherTune: (tuneID: String, userTuneID: String)
    }

    /// This tune, Sally Ann, and three recordings: one unfiled, one on Sally Ann, one on this tune.
    private func seeded() async throws -> Seeded {
        let store = try root.open()
        let commands = Commands(store: store)
        let thisTune = try await commands.createTune(
            TuneInput(title: "Forked Deer"), userTune: UserTuneInput(status: "known"), at: noon
        ).tuneID
        let other = try await commands.createTune(
            TuneInput(title: "Sally Ann"), userTune: UserTuneInput(status: "known"), at: noon)
        try await store.write { writer in
            try writer.put(
                Recording(id: "loose", tuneID: nil, source: "microphone", addedAt: noon, state: "ready"), at: noon)
            try writer.put(
                Recording(id: "sally", tuneID: other.tuneID, source: "microphone", addedAt: noon, state: "ready"),
                at: noon)
            try writer.put(
                Recording(id: "mine", tuneID: thisTune, source: "microphone", addedAt: noon, state: "ready"), at: noon)
        }
        return Seeded(store: store, thisTune: thisTune, otherTune: other)
    }

    private func picker(
        _ seeded: Seeded, onLateFailure: @escaping @MainActor (String) -> Void = { _ in },
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> LinkRecordingPickerModel {
        let model = LinkRecordingPickerModel(
            store: seeded.store, tuneID: seeded.thisTune, tuneTitle: "Forked Deer", analytics: sink.client,
            onLateFailure: onLateFailure)
        try await eventually(sourceLocation: sourceLocation) { model.groups != nil }
        return model
    }

    private func row(_ id: String, in model: LinkRecordingPickerModel) throws -> LinkRecordingRow {
        let groups = try #require(model.groups)
        return try #require((groups.notLinked + groups.otherTunes).first { $0.id == id })
    }

    private func tuneID(of id: String, in store: CrosstuneStore) async throws -> String? {
        try await store.read { db in try Recording.fetchOne(db, key: id) }?.tuneID
    }

    private var filedFrom: [AnalyticsValue?] {
        sink.captures.filter { $0.name == "recording_filed" }.map { $0.properties["from"] }
    }

    @Test func linksAnUnfiledRecordingAndKeepsItInPlace() async throws {
        let seeded = try await seeded()
        let model = try await picker(seeded)
        let loose = try row("loose", in: model)
        #expect(model.step(for: loose) == .link)

        await model.perform(loose)

        #expect(try await tuneID(of: "loose", in: seeded.store) == seeded.thisTune)
        #expect(filedFrom == [.string("unfiled")])
        try await eventually { model.groups?.notLinked.first?.view.tuneID == seeded.thisTune }
        let kept = try row("loose", in: model)
        #expect(kept.isAdded)
        #expect(model.groups?.notLinked.map(\.id) == ["loose"], "the linked row stays in Not Linked")
        #expect(model.step(for: kept) == .undo)
    }

    @Test func stepAsksBeforeMovingFromAnotherTune() async throws {
        let model = try await picker(try await seeded())
        let sally = try row("sally", in: model)
        #expect(sally.origin == .otherTune(title: "Sally Ann"))
        #expect(model.step(for: sally) == .askToMove(from: "Sally Ann"))
    }

    @Test func movesAndReportsFromOtherTune() async throws {
        let seeded = try await seeded()
        let model = try await picker(seeded)

        await model.perform(try row("sally", in: model))

        #expect(try await tuneID(of: "sally", in: seeded.store) == seeded.thisTune)
        #expect(filedFrom == [.string("other_tune")])
        try await eventually { model.groups?.otherTunes.first?.view.tuneID == seeded.thisTune }
        #expect(try row("sally", in: model).isAdded)
        #expect(model.groups?.otherTunes.map(\.id) == ["sally"], "the moved row stays in Linked to Other Tunes")
    }

    @Test func undoPutsAMovedRecordingBack() async throws {
        let seeded = try await seeded()
        let model = try await picker(seeded)
        await model.perform(try row("sally", in: model))
        let moved = try row("sally", in: model)

        await model.perform(moved)

        #expect(try await tuneID(of: "sally", in: seeded.store) == seeded.otherTune.tuneID)
        #expect(
            filedFrom == [.string("other_tune"), .string("other_tune")], "the move back files it under Sally Ann")
        #expect(sink.captures.last?.properties["tune_id"] == .string(seeded.otherTune.tuneID))
        try await eventually { model.groups?.otherTunes.first?.view.tuneID == seeded.otherTune.tuneID }
        #expect(try row("sally", in: model).isAdded == false)
    }

    @Test func undoOfAMoveToADeletedTuneLeavesItUnfiled() async throws {
        let seeded = try await seeded()
        let model = try await picker(seeded)
        await model.perform(try row("sally", in: model))
        try await Commands(store: seeded.store).deleteTunes([seeded.otherTune.userTuneID], deleteRecordings: false)

        await model.perform(try row("sally", in: model))

        #expect(model.failure == nil)
        #expect(try await tuneID(of: "sally", in: seeded.store) == nil)
        #expect(sink.captures.last?.name == "recording_unfiled")
        try await eventually { model.groups?.notLinked.map(\.id) == ["sally", "loose"] }
    }

    @Test func ignoresASecondToggleWhileTheFirstIsInFlight() async throws {
        let seeded = try await seeded()
        let model = try await picker(seeded)
        let loose = try row("loose", in: model)
        async let firstLink: Void = model.perform(loose)
        async let secondLink: Void = model.perform(loose)
        _ = await (firstLink, secondLink)
        #expect(sink.captures.map(\.name) == ["recording_filed"])

        let linked = try row("loose", in: model)
        async let firstUndo: Void = model.perform(linked)
        async let secondUndo: Void = model.perform(linked)
        _ = await (firstUndo, secondUndo)
        #expect(sink.captures.map(\.name) == ["recording_filed", "recording_unfiled"])
        #expect(try await tuneID(of: "loose", in: seeded.store) == nil)
    }

    @Test func ignoresATapWhileTheRowsMoveRuns() async throws {
        let seeded = try await seeded()
        let model = try await picker(seeded)
        let sally = try row("sally", in: model)
        // Holds the store's writer, so the move waits behind it.
        let release = DispatchSemaphore(value: 0)
        var holder: Task<Void, any Error>?
        await withCheckedContinuation { (entered: CheckedContinuation<Void, Never>) in
            holder = Task.detached {
                try await seeded.store.write { _ in
                    entered.resume()
                    release.wait()
                }
            }
        }

        let move = Task { await model.perform(sally) }
        try await eventually { model.step(for: sally) == .busy }
        release.signal()
        try await holder?.value
        await move.value

        #expect(model.step(for: try row("sally", in: model)) == .undo)
    }

    /// The close is heard once the writes running at close have finished, so the page acts on a
    /// link however long it takes; at once when none runs.
    @Test func closeIsHeardOnceItsWritesFinish() async throws {
        let seeded = try await seeded()
        let model = try await picker(seeded)
        let sally = try row("sally", in: model)
        // Holds the store's writer, so the move waits behind it.
        let release = DispatchSemaphore(value: 0)
        var holder: Task<Void, any Error>?
        await withCheckedContinuation { (entered: CheckedContinuation<Void, Never>) in
            holder = Task.detached {
                try await seeded.store.write { _ in
                    entered.resume()
                    release.wait()
                }
            }
        }
        let move = Task { await model.perform(sally) }
        try await eventually { model.step(for: sally) == .busy }

        var settled = 0
        model.close { settled += 1 }
        #expect(settled == 0, "a link still running holds the close")
        release.signal()
        try await holder?.value
        await move.value
        #expect(settled == 1)
        #expect(try await tuneID(of: "sally", in: seeded.store) == seeded.thisTune)

        let idle = try await picker(seeded)
        var idleSettled = 0
        idle.close { idleSettled += 1 }
        #expect(idleSettled == 1, "with nothing running the close is heard at once")
    }

    /// Return acts only on a lone match that is still open, and asks before a move.
    @Test func returnLinksTheOnlyMatch() async throws {
        let seeded = try await seeded()
        try await seeded.store.write { writer in
            for (id, label) in [("porch", "Porch"), ("barn", "Barn")] {
                try writer.put(
                    Recording(id: id, tuneID: nil, source: "microphone", addedAt: noon, label: label, state: "ready"),
                    at: noon)
            }
        }
        let model = try await picker(seeded)

        model.query = "porch"
        #expect(await model.submitSearch() == .picked)
        #expect(try await tuneID(of: "porch", in: seeded.store) == seeded.thisTune)
        try await eventually { (try? row("porch", in: model).isAdded) == true }
        #expect(await model.submitSearch() == .nothing, "Return never undoes")
        #expect(try await tuneID(of: "porch", in: seeded.store) == seeded.thisTune)

        model.query = "sally"
        #expect(await model.submitSearch() == .asked, "the sheet leaves focus to the question")
        #expect(model.pendingMove?.id == "sally", "the move question opens")
        #expect(try await tuneID(of: "sally", in: seeded.store) == seeded.otherTune.tuneID)

        model.query = "r"
        #expect(await model.submitSearch() == .dismissKeyboard, "several matches only close the keyboard")
        model.query = ""
        #expect(await model.submitSearch() == .dismissKeyboard, "a blank search only closes the keyboard")

        let thisUserTune = try #require(
            try await seeded.store.read { db in
                try UserTune.filter(UserTune.CodingKeys.tuneID == seeded.thisTune).fetchOne(db)
            })
        try await Commands(store: seeded.store).deleteTunes([thisUserTune.id], deleteRecordings: false)
        model.query = "barn"
        #expect(await model.submitSearch() == .nothing, "a link that fails picks nothing")
        #expect(model.failure == CommandError.tuneNotFoundMessage)
    }

    @Test func reportsALateFailureAfterClose() async throws {
        let seeded = try await seeded()
        var late: String?
        let model = try await picker(seeded) { late = $0 }
        let loose = try row("loose", in: model)
        let thisUserTune = try #require(
            try await seeded.store.read { db in
                try UserTune.filter(UserTune.CodingKeys.tuneID == seeded.thisTune).fetchOne(db)
            })
        try await Commands(store: seeded.store).deleteTunes([thisUserTune.id], deleteRecordings: false)
        model.close {}

        await model.perform(loose)

        #expect(late == CommandError.tuneNotFoundMessage)
        #expect(model.failure == nil)
    }

    @Test func leavesOutLinksAndDeletedRecordings() async throws {
        let seeded = try await seeded()
        try await seeded.store.write { writer in
            try writer.put(
                RecordingLink(
                    id: "youtube", tuneID: seeded.otherTune.tuneID, url: "https://www.youtube.com/watch?v=abc",
                    provider: "youtube"), at: noon)
            try writer.put(
                Recording(
                    id: "deleted", deletedAt: noon, tuneID: nil, source: "microphone", addedAt: noon, state: "ready"),
                at: noon)
        }
        let model = try await picker(seeded)
        let groups = try #require(model.groups)
        #expect(groups.notLinked.map(\.id) == ["loose"])
        #expect(groups.otherTunes.map(\.id) == ["sally"])
    }

    @Test func saysWhyNothingIsListed() async throws {
        let empty = LinkRecordingPickerModel(
            store: try root.open(), tuneID: thisTuneID, tuneTitle: "Forked Deer", analytics: sink.client)
        try await eventually { empty.groups != nil }
        #expect(empty.hint == LinkRecordingText.empty)

        let model = try await picker(try await seeded())
        #expect(model.hint == nil)
        model.query = "no such recording"
        #expect(model.hint == RecordingsListText.nothingMatches)
    }

    @Test(arguments: PickerRowControlCase.allCases)
    func theRowsControlOnlyPlaysStopsOrDownloads(_ example: PickerRowControlCase) {
        #expect(LinkRecordingPickerRow.controlForPickerRow(example.content) == example.control)
    }
}
