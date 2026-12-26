import CrosstuneStore
import CrosstuneVocabulary
import Foundation

public enum RecordingSort: String, SortKind {
    case added
    case recorded
    case title
    case tune

    public var isDate: Bool { self == .added || self == .recorded }

    public var label: String {
        switch self {
        case .added: "Date Added"
        case .recorded: "Date Recorded"
        case .title: "Title"
        case .tune: "Tune"
        }
    }
}

public typealias RecordingSortChoice = SortChoice<RecordingSort>

extension SortChoice where Sort == RecordingSort {
    public static var storageKey: String { "recordingsSort.v2" }  // gitleaks:allow -- a defaults key, not a secret
    public static var `default`: SortChoice { SortChoice(sort: .added, descending: true) }
}

/// One tune's recordings: own before imported, each newest added first.
public struct TuneRecordings: Identifiable, Hashable, Sendable {
    public let tuneID: String
    public let tuneTitle: String
    public let views: [RecordingView]

    public var id: String { tuneID }
}

public enum FiledRecordings: Equatable, Sendable {
    case flat([RecordingView])
    case byTune([TuneRecordings])
}

public enum RecordingsListText {
    public static let search = "Search Recordings"
    public static let filed = "Filed"
    public static let unfiled = "Unfiled"
    public static let nothingMatches = CatalogScreen.nothingMatches
    public static let goToTune = "Go to Tune"

    public static func openTune(_ title: String) -> String { "Open \(title)" }

    /// The list header's count: "24 recordings", or "3 of 24 recordings" when narrowed.
    public static func countLabel(visible: Int, total: Int) -> String {
        if visible != total { return "\(groupedThousands(visible)) of \(groupedThousands(total)) recordings" }
        return recordings(total)
    }

    // MARK: Selection

    public static let linkToTune = "Link to Tune"
    /// The action VoiceOver reads before each tune picker row: "Link to Kitchen Girl, …".
    public static let linkTo = "Link to"
    /// The View menu's way into the recordings' selection.
    public static let selectRecordings = "Select Recordings"
    nonisolated public static let deleteSyncedNoteMany = "They are removed from every device."
    nonisolated public static let deleteUnsyncedNoteMany = "Some have not been uploaded, so this cannot be undone."

    /// "1 recording" or "3 recordings": the selection's title, and the count in its words.
    nonisolated public static func recordings(_ count: Int) -> String {
        StatsCopy.countRecordings(count)
    }

    /// The undo banner after a link: "Linked 3 recordings to Kitchen Girl".
    nonisolated public static func linked(_ count: Int, to tune: String) -> String {
        "Linked \(recordings(count)) to \(tune)"
    }

    /// The Mac Actions menu's delete: "Delete 3 Recordings".
    nonisolated public static func delete(_ count: Int) -> String {
        "Delete \(count == 1 ? "1 Recording" : "\(groupedThousands(count)) Recordings")"
    }

    /// The bulk delete question: "Delete 3 recordings?".
    nonisolated public static func deleteTitle(_ count: Int) -> String {
        "Delete \(recordings(count))?"
    }

    /// How many selected recordings a delete keeps, since a piece split from each still plays
    /// from its audio.
    nonisolated public static func held(_ count: Int) -> String {
        count == 1
            ? "1 is still splitting and will stay." : "\(groupedThousands(count)) are still splitting and will stay."
    }

    /// What deleting the selected `views` costs. One recording that the delete takes is asked
    /// about in the single delete's words; otherwise ``deleteMessage(deleting:notUploaded:held:)``.
    nonisolated public static func deleteMessage(_ views: [RecordingView], held: Set<String>) -> String {
        if views.count == 1, held.isEmpty { return RecordingsModel.deleteMessage(views[0]) }
        let deleting = RecordingBulkDeleteQuestion.deleting(views, held: held)
        return deleteMessage(
            deleting: deleting.count, notUploaded: deleting.contains(where: RecordingsModel.existsOnlyHere),
            held: held.count)
    }

    /// What a bulk delete costs, as the single delete says it: removed from every device, or,
    /// when one of the `deleting` recordings was never uploaded, that it cannot be undone. Then
    /// how many `held` recordings stay.
    nonisolated public static func deleteMessage(deleting: Int, notUploaded: Bool, held: Int) -> String {
        var lines: [String] = []
        if deleting == 1 {
            lines.append(notUploaded ? RecordingsModel.deleteUnsyncedNote : RecordingsModel.deleteSyncedNote)
        } else if deleting > 1 {
            lines.append(notUploaded ? deleteUnsyncedNoteMany : deleteSyncedNoteMany)
        }
        if held > 0 { lines.append(Self.held(held)) }
        return lines.joined(separator: " ")
    }
}

/// One block of the iPhone recordings list, top to bottom.
public enum RecordingsSection: Equatable, Sendable {
    case unfinished
    /// The count line over a list that a search or filter has emptied.
    case count
    case unfiled
    case tunes
    case storage
}

/// The recordings screen's two sections: those with no tune, and those filed under one.
public struct RecordingArrangement: Equatable, Sendable {
    public let unfiled: [RecordingView]
    public let filed: FiledRecordings
    /// Every recording both sections show, in screen order: the selection's rows.
    public let views: [RecordingView]
    /// The ids of ``views``, in the same order.
    public let ids: [String]

    init(unfiled: [RecordingView], filed: FiledRecordings) {
        self.unfiled = unfiled
        self.filed = filed
        switch filed {
        case .flat(let views): self.views = unfiled + views
        case .byTune(let tunes): self.views = unfiled + tunes.flatMap(\.views)
        }
        ids = views.map(\.id)
    }

    /// ``views`` and ``ids`` follow from the two sections, so only the sections are compared.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.unfiled == rhs.unfiled && lhs.filed == rhs.filed
    }

    /// True when neither section has a recording.
    public var isEmpty: Bool {
        guard unfiled.isEmpty else { return false }
        switch filed {
        case .flat(let views): return views.isEmpty
        case .byTune(let tunes): return tunes.isEmpty
        }
    }

    /// The same sections in the same order with only the recordings in `ids`, so one place's
    /// recordings show as the list shows them. A tune with none of them is left out.
    func narrowed(to ids: Set<String>) -> RecordingArrangement {
        func kept(_ views: [RecordingView]) -> [RecordingView] { views.filter { ids.contains($0.id) } }
        let filed: FiledRecordings =
            switch filed {
            case .flat(let views): .flat(kept(views))
            case .byTune(let tunes):
                .byTune(
                    tunes.compactMap { tune in
                        let views = kept(tune.views)
                        guard !views.isEmpty else { return nil }
                        return TuneRecordings(tuneID: tune.tuneID, tuneTitle: tune.tuneTitle, views: views)
                    })
            }
        return RecordingArrangement(unfiled: kept(unfiled), filed: filed)
    }

    /// How many recordings both sections show.
    public var count: Int { views.count }

    /// The sections the iPhone list shows, in order: absent ones left out, storage last. The
    /// count rides on the first group's header, and `showsCountAlone` gives it a row with no
    /// group. While an empty state shows over the list, the storage row hides so it never sits under
    /// the empty state's words.
    public static func sectionOrder(
        hasUnfinished: Bool, hasUnfiled: Bool, tuneCount: Int, showsCountAlone: Bool = false,
        showsEmptyState: Bool = false
    ) -> [RecordingsSection] {
        var order: [RecordingsSection] = []
        if hasUnfinished { order.append(.unfinished) }
        if showsCountAlone { order.append(.count) }
        if hasUnfiled { order.append(.unfiled) }
        if tuneCount > 0 { order.append(.tunes) }
        return showsEmptyState ? order : order + [.storage]
    }

    nonisolated private static let folding: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    public static func arrange(_ views: [RecordingView], choice: RecordingSortChoice, query: String)
        -> RecordingArrangement
    {
        arrange(views.map(ArrangeableRecording.init), choice: choice, query: query)
    }

    /// ``arrange(_:choice:query:)`` over recordings whose labels are already trimmed and folded.
    static func arrange(_ recordings: [ArrangeableRecording], choice: RecordingSortChoice, query: String)
        -> RecordingArrangement
    {
        let needle = FoldedText(query)
        let visible =
            needle.isEmpty ? recordings : recordings.filter { $0.fields.contains { containsText($0, needle) } }
        let unfiled = visible.filter { $0.view.tuneID == nil }
        let filed = visible.filter { $0.view.tuneID != nil }

        switch choice.sort {
        case .added, .recorded:
            let order = (choice.sort == .added ? byAdded : byRecorded)(choice.descending)
            return RecordingArrangement(unfiled: sort(unfiled, order), filed: .flat(sort(filed, order)))
        case .title:
            let order = byTitle(descending: choice.descending)
            return RecordingArrangement(unfiled: sort(unfiled, order), filed: .flat(sort(filed, order)))
        case .tune:
            return RecordingArrangement(
                unfiled: sort(unfiled, byAddedForAFirst(choice.descending)),
                filed: .byTune(groupByTune(filed, descending: choice.descending)))
        }
    }

    private typealias Order = (ArrangeableRecording, ArrangeableRecording) -> Int

    // Swift's sort makes no stability promise, so ties keep their input order explicitly.
    nonisolated private static func sort(_ recordings: [ArrangeableRecording], _ order: Order) -> [RecordingView] {
        recordings.enumerated().sorted { a, b in
            let result = order(a.element, b.element)
            return result == 0 ? a.offset < b.offset : result < 0
        }.map(\.element.view)
    }

    nonisolated private static func sign<T: Comparable>(_ a: T, _ b: T) -> Int { a < b ? -1 : a > b ? 1 : 0 }

    /// The Recordings tab's default order, as a comparison: negative when `a` comes first. Use it
    /// wherever recordings are listed newest added first, so every list agrees with this screen.
    ///
    /// Equal instants break by id, so the order is stable and reversing it mirrors it exactly.
    nonisolated static func newestAddedFirst(_ a: Recording, _ b: Recording) -> Int {
        let byDate = sign(b.addedAt.milliseconds, a.addedAt.milliseconds)
        return byDate != 0 ? byDate : sign(b.id, a.id)
    }

    nonisolated private static func newestAddedFirst(_ a: ArrangeableRecording, _ b: ArrangeableRecording) -> Int {
        newestAddedFirst(a.view.recording, b.view.recording)
    }

    nonisolated private static func byAdded(_ descending: Bool) -> Order {
        { a, b in descending ? newestAddedFirst(a, b) : -newestAddedFirst(a, b) }
    }

    // Title and Tune start at A, which reads as newest first for the dates beside them.
    nonisolated private static func byAddedForAFirst(_ descending: Bool) -> Order {
        byAdded(!descending)
    }

    nonisolated private static func byRecorded(_ descending: Bool) -> Order {
        { a, b in recordedOrder(a.view.recording, b.view.recording, descending: descending) }
    }

    /// The Date recorded sort, as a comparison: negative when `a` comes first. Use it wherever
    /// recordings are listed by when they were played, so every list agrees with this screen.
    ///
    /// A partial date is stored as the start of its period, so it sorts there with no adjustment.
    /// Unknown dates come last in both directions; equal or unknown dates fall back to date added.
    nonisolated static func recordedOrder(_ a: Recording, _ b: Recording, descending: Bool) -> Int {
        let added = descending ? newestAddedFirst(a, b) : -newestAddedFirst(a, b)
        let x = a.knownRecordedDate?.at.milliseconds
        let y = b.knownRecordedDate?.at.milliseconds
        guard let x, let y else {
            let unknown = (x == nil ? 1 : 0) - (y == nil ? 1 : 0)
            return unknown != 0 ? unknown : added
        }
        let order = descending ? sign(y, x) : sign(x, y)
        return order != 0 ? order : added
    }

    nonisolated private static func compare(_ a: String, _ b: String) -> Int {
        switch a.compare(b, options: folding, locale: Locale.current) {
        case .orderedAscending: -1
        case .orderedSame: 0
        case .orderedDescending: 1
        }
    }

    nonisolated private static func byTitle(descending: Bool) -> Order {
        let dates = byAddedForAFirst(descending)
        return { a, b in
            let (x, y) = (a.label, b.label)
            if x.isEmpty || y.isEmpty {
                let untitled = (x.isEmpty ? 1 : 0) - (y.isEmpty ? 1 : 0)
                return untitled != 0 ? untitled : dates(a, b)
            }
            let order = compare(x, y)
            return order != 0 ? (descending ? -order : order) : dates(a, b)
        }
    }

    nonisolated private static func groupByTune(_ recordings: [ArrangeableRecording], descending: Bool)
        -> [TuneRecordings]
    {
        var order: [String] = []
        var members: [String: [ArrangeableRecording]] = [:]
        var titles: [String: String] = [:]
        for recording in recordings {
            guard let tuneID = recording.view.tuneID else { continue }
            if members[tuneID] == nil {
                order.append(tuneID)
                titles[tuneID] = recording.view.tuneTitle ?? ""
            }
            members[tuneID, default: []].append(recording)
        }
        let sorted = order.sorted { a, b in
            let result = compare(titles[a] ?? "", titles[b] ?? "")
            let directed = descending ? -result : result
            return directed != 0 ? directed < 0 : a < b
        }
        return sorted.map { tuneID in
            TuneRecordings(
                tuneID: tuneID, tuneTitle: titles[tuneID] ?? "",
                views: sort(members[tuneID] ?? [], ownFirstThenNewestAdded))
        }
    }

    nonisolated private static func ownFirstThenNewestAdded(_ a: ArrangeableRecording, _ b: ArrangeableRecording)
        -> Int
    {
        let imported = { (recording: ArrangeableRecording) in
            recording.view.recording.origin == RecordingText.ownOrigin ? 0 : 1
        }
        let order = imported(a) - imported(b)
        return order != 0 ? order : newestAddedFirst(a, b)
    }
}

/// A recording with the label it sorts by and the text a search reads worked out once, when the
/// store is read, rather than in every comparison.
struct ArrangeableRecording: Hashable, Sendable {
    let view: RecordingView
    /// The trimmed label, empty for an untitled recording.
    let label: String
    /// The label, the tune's title, and the shown location name, folded.
    let fields: [FoldedText]

    init(_ view: RecordingView) {
        self.view = view
        label = trimmedText(view.recording.label ?? "")
        fields = Self.searchFields(label: label, tuneTitle: view.tuneTitle, place: view.shownPlace)
    }

    /// What the Recordings tab's search reads for a recording, folded. Pass the tune whose title
    /// should match, which a list may take from somewhere other than the view's current tune.
    static func searchFields(_ view: RecordingView, tuneTitle: String?) -> [FoldedText] {
        searchFields(label: trimmedText(view.recording.label ?? ""), tuneTitle: tuneTitle, place: view.shownPlace)
    }

    private static func searchFields(label: String, tuneTitle: String?, place: String?) -> [FoldedText] {
        [label, tuneTitle ?? "", place ?? ""].map(FoldedText.init)
    }
}
