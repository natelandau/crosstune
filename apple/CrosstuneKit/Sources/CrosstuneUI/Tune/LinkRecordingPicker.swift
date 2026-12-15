import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import Observation
import os

/// The words of the tune page's Link Recording picker, the same on every platform.
enum LinkRecordingText {
    /// The start card's button and the Recordings "+" menu's item.
    static let item = "Link Recording…"
    static let title = "Link Recording"
    static let notLinked = "Not Linked"
    static let otherTunes = "Linked to Other Tunes"
    static let move = "Move"
    static let empty = "No other recordings to link. Recordings you make or add show here."

    /// The line under a row on another tune: "Linked to Sally Ann".
    static func linkedTo(_ tune: String) -> String { "Linked to \(tune)" }

    /// The line under a row moved to this tune in this visit: "Moved from Sally Ann".
    static func movedFrom(_ tune: String) -> String { "Moved from \(tune)" }

    /// The move question's title, named for this tune: "Move to Forked Deer?".
    static func moveTitle(_ tune: String) -> String { "Move to \(tune)?" }

    /// The move question's message, named for the tune the recording leaves.
    static func moveMessage(_ tune: String) -> String {
        "This recording is linked to \(tune). Moving it removes it from \(tune)."
    }
}

/// Where a recording in the picker was before this visit: on no tune, or on another tune.
enum LinkRecordingOrigin: Hashable, Sendable {
    case unfiled
    case otherTune(title: String)

    /// The title of the tune the recording was on, or nil for one on no tune.
    var tuneTitle: String? {
        switch self {
        case .unfiled: nil
        case .otherTune(let title): title
        }
    }
}

/// One recording the picker lists.
struct LinkRecordingRow: Identifiable, Hashable, Sendable {
    let view: RecordingView
    /// The group the row shows in, which a link in this visit leaves unchanged.
    let origin: LinkRecordingOrigin
    /// Linked or moved to this tune in this visit.
    let isAdded: Bool

    var id: String { view.id }
}

/// The picker's two groups, each newest added first.
struct LinkRecordingGroups: Equatable, Sendable {
    let notLinked: [LinkRecordingRow]
    let otherTunes: [LinkRecordingRow]

    var isEmpty: Bool { notLinked.isEmpty && otherTunes.isEmpty }
}

/// A row the picker can list, with the text a search reads worked out once, when the store or
/// this visit's links change, rather than at every keystroke.
struct LinkRecordingCandidate: Equatable, Sendable {
    let row: LinkRecordingRow
    /// What the Recordings tab's search reads, with the title of the tune the row came from, so a
    /// row moved this visit never matches this tune's title.
    let fields: [FoldedText]
}

/// The rule that sorts the musician's recordings into the picker's groups.
enum LinkRecordingGrouping {
    /// Groups every recording not on `tuneID`, narrowed by `query` as the Recordings tab's search
    /// narrows, which also matches the title of the tune a row came from.
    ///
    /// - Parameters:
    ///   - listed: Each recording whose link started in this visit, with the group it showed in.
    ///     It keeps that row in place while the store catches up with a link or an undo, though
    ///     the store may say it is on this tune. Any other recording on this tune is left out.
    ///   - added: The listed recordings linked now, which show checked.
    static func groups(
        _ views: [RecordingView], tuneID: String, query: String, listed: [String: LinkRecordingOrigin],
        added: Set<String>
    ) -> LinkRecordingGroups {
        groups(candidates(views, tuneID: tuneID, listed: listed, added: added), query: query)
    }

    /// Every recording the picker lists for `tuneID`, newest added first, before any search.
    /// `listed` and `added` are as in ``groups(_:tuneID:query:listed:added:)``.
    static func candidates(
        _ views: [RecordingView], tuneID: String, listed: [String: LinkRecordingOrigin], added: Set<String>
    ) -> [LinkRecordingCandidate] {
        var rows: [LinkRecordingRow] = []
        for view in views {
            let isAdded = added.contains(view.id)
            // A row on another tune and not checked takes its group from the store, so an undo
            // to a tune deleted since shows it under Not Linked.
            if let origin = listed[view.id], view.tuneID == tuneID || isAdded {
                rows.append(LinkRecordingRow(view: view, origin: origin, isAdded: isAdded))
            } else if view.tuneID != tuneID {
                rows.append(LinkRecordingRow(view: view, origin: origin(of: view), isAdded: false))
            }
        }
        rows.sort { RecordingArrangement.newestAddedFirst($0.view.recording, $1.view.recording) < 0 }
        return rows.map { row in
            LinkRecordingCandidate(
                row: row, fields: ArrangeableRecording.searchFields(row.view, tuneTitle: row.origin.tuneTitle))
        }
    }

    /// Narrows `candidates` to those matching `query` and splits them into the two groups,
    /// keeping their order.
    static func groups(_ candidates: [LinkRecordingCandidate], query: String) -> LinkRecordingGroups {
        let needle = FoldedText(query)
        let shown =
            needle.isEmpty
            ? candidates.map(\.row)
            : candidates.filter { $0.fields.contains { containsText($0, needle) } }.map(\.row)
        return LinkRecordingGroups(
            notLinked: shown.filter { $0.origin == .unfiled }, otherTunes: shown.filter { $0.origin != .unfiled })
    }

    private static func origin(of view: RecordingView) -> LinkRecordingOrigin {
        guard view.tuneID != nil else { return .unfiled }
        return .otherTune(title: view.tuneTitle ?? "")
    }
}

/// What a tap on a picker row does.
enum LinkRecordingStep: Equatable {
    case link
    /// The recording is on the named tune, so the view asks before it moves.
    case askToMove(from: String)
    /// Takes back this visit's link or move.
    case undo
    /// The row's link or undo is still running, so the tap does nothing.
    case busy
}

/// The Link Recording picker's state: the musician's recordings not on one tune, in two groups,
/// that a tap links to the tune, several in one visit, and a second tap puts back.
@MainActor
@Observable
final class LinkRecordingPickerModel: PickerSource {
    var query = ""
    /// The last link's failure while the sheet is open, cleared by the next one.
    private(set) var failure: String?
    /// The row whose move Return started, for the view to ask about. The view calls
    /// ``perform(_:)`` after Move and clears this either way.
    var pendingMove: LinkRecordingRow?

    let tuneID: String
    let tuneTitle: String

    private let store: CrosstuneStore
    private let analytics: AnalyticsClient
    private let recordings: LiveQuery<[RecordingView]?>
    /// Each recording whose link started in this visit, with the group it came from. Kept for
    /// the whole visit, so a row stays in place whatever the store says while a write lands.
    private var listed: [String: LinkRecordingOrigin] = [:]
    /// Each recording this visit has linked and not undone, with its tune before the link, for
    /// its undo.
    private var earlier: [String: [String: String?]] = [:]
    /// Recordings whose link or undo is running.
    @ObservationIgnored private var changing: Set<String> = []
    @ObservationIgnored private var isClosed = false
    /// Hears that the writes still running at close have finished.
    @ObservationIgnored private var onSettled: (@MainActor () -> Void)?
    /// Takes a failure that lands after the sheet has closed, which has no line of its own left.
    @ObservationIgnored private let onLateFailure: @MainActor (String) -> Void
    @ObservationIgnored private var candidates: (key: CandidatesKey, candidates: [LinkRecordingCandidate])?
    @ObservationIgnored private var grouped: (key: CandidatesKey, query: String, groups: LinkRecordingGroups)?
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "link-recording-picker")

    private struct CandidatesKey: Equatable {
        let views: [RecordingView]
        let listed: [String: LinkRecordingOrigin]
        let added: Set<String>
    }

    /// The recordings this visit has linked and not undone.
    private var added: Set<String> { Set(earlier.keys) }

    init(
        store: CrosstuneStore, tuneID: String, tuneTitle: String, analytics: AnalyticsClient = .noop,
        onLateFailure: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.store = store
        self.tuneID = tuneID
        self.tuneTitle = tuneTitle
        self.analytics = analytics
        self.onLateFailure = onLateFailure
        recordings = LiveQuery(store, initial: nil) { db in try RecordingsModel.fetchViews(db) }
    }

    /// The rows to list, narrowed by ``query``. Nil until the store is read, so an unread store
    /// never shows the empty text. Sorted again only when the recordings or this visit's links
    /// change, and narrowed again only when those or the query change.
    var groups: LinkRecordingGroups? {
        guard let views = recordings.value else { return nil }
        let key = CandidatesKey(views: views, listed: listed, added: added)
        if let grouped, grouped.key == key, grouped.query == query { return grouped.groups }
        let sorted: [LinkRecordingCandidate]
        if let candidates, candidates.key == key {
            sorted = candidates.candidates
        } else {
            sorted = LinkRecordingGrouping.candidates(views, tuneID: tuneID, listed: listed, added: added)
            candidates = (key, sorted)
        }
        let groups = LinkRecordingGrouping.groups(sorted, query: query)
        grouped = (key, query, groups)
        return groups
    }

    /// The empty text when no recording is left to link, or Nothing matches when the search
    /// hides them all.
    var hint: String? {
        guard let views = recordings.value, let groups, groups.isEmpty else { return nil }
        let listsAny = views.contains { $0.tuneID != tuneID || listed[$0.id] != nil }
        return listsAny ? RecordingsListText.nothingMatches : LinkRecordingText.empty
    }

    /// What a tap on `row` does. Ask it at the tap, since a row whose write is running ignores it.
    func step(for row: LinkRecordingRow) -> LinkRecordingStep {
        if changing.contains(row.id) { return .busy }
        if row.isAdded { return .undo }
        guard let title = row.origin.tuneTitle else { return .link }
        return .askToMove(from: title)
    }

    /// Links the row's recording to the tune, or undoes this visit's link of it. A move from
    /// another tune runs here once the view has asked. A recording whose link or undo is running
    /// is left alone, so a double tap writes once.
    func perform(_ row: LinkRecordingRow) async {
        let id = row.id
        guard changing.insert(id).inserted else { return }
        defer { finish(id) }
        failure = nil
        do {
            if earlier[id] != nil {
                try await undo(id)
            } else {
                try await link(row)
            }
        } catch {
            Self.logger.warning("A recording link from the tune page failed: \(error)")
            if isClosed {
                onLateFailure(failureMessage(error))
            } else {
                failure = failureMessage(error)
            }
        }
    }

    private func link(_ row: LinkRecordingRow) async throws {
        // Listed before the write, so the row holds its place if the store reports the link first.
        listed[row.id] = row.origin
        let moved = try await Commands(store: store).linkRecordings([row.id], to: tuneID)
        // A recording deleted since the list was read links nothing, so there is nothing to mark.
        guard !moved.isEmpty else { return }
        analytics.recordingFiled(row.view.recording, under: tuneID)
        earlier[row.id] = moved
    }

    private func undo(_ id: String) async throws {
        guard let before = earlier[id] else { return }
        // Read back in the same write, since the undo leaves a recording unfiled when its earlier
        // tune is gone.
        let after = try await store.write { writer in
            try writer.restoreRecordingTunes(before)
            return try Recording.fetchOne(writer.db, key: id)
        }
        earlier[id] = nil
        guard let after, after.deletedAt == nil, after.tuneID != tuneID else { return }
        if let restored = after.tuneID {
            var filedHere = after
            filedHere.tuneID = tuneID
            analytics.recordingFiled(filedHere, under: restored)
        } else {
            analytics.recordingUnfiled(after)
        }
    }

    /// Return links the only match. Every match counts, the added ones included, so Return never
    /// undoes a row or picks one of several. A match on another tune opens the move question
    /// through ``pendingMove`` instead, and says `.asked`. Says `.picked` only when the link landed.
    func submitSearch() async -> PickerSubmit {
        guard let groups else { return .nothing }
        let shown = groups.notLinked + groups.otherTunes
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, shown.count <= 1 else {
            return .dismissKeyboard
        }
        guard let only = shown.first else { return .nothing }
        switch step(for: only) {
        case .undo, .busy:
            return .nothing
        case .askToMove:
            pendingMove = only
            return .asked
        case .link:
            await perform(only)
            return earlier[only.id] != nil ? .picked : .nothing
        }
    }

    /// The sheet has gone, so a failure still to land reports through `onLateFailure`. Calls
    /// `onSettled` once no link or undo is running, at once when none is, so the page acts on
    /// what the picker wrote however long a write takes.
    func close(onSettled: @escaping @MainActor () -> Void) {
        isClosed = true
        if changing.isEmpty {
            onSettled()
        } else {
            self.onSettled = onSettled
        }
    }

    private func finish(_ id: String) {
        changing.remove(id)
        guard changing.isEmpty, let settled = onSettled else { return }
        onSettled = nil
        settled()
    }
}
