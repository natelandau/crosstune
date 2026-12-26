import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import GRDB
import Observation
import os

/// A tune in a list: the item that puts it there, with the tune and the musician's row for it.
public struct ListEntry: Hashable, Sendable, Identifiable {
    public let item: ListItem
    public let tune: Tune
    public let userTune: UserTune
    /// The tune's live recordings and links in the order its screen shows them, which the row's
    /// play button chooses from.
    public let recordings: [Recording]
    /// This device's file for each recording that has one, by recording id.
    public let files: [String: RecordingFile]
    public let links: [RecordingLink]

    public init(
        item: ListItem, tune: Tune, userTune: UserTune, recordings: [Recording], files: [String: RecordingFile],
        links: [RecordingLink]
    ) {
        self.item = item
        self.tune = tune
        self.userTune = userTune
        self.recordings = recordings
        self.files = files
        self.links = links
    }

    public var id: String { item.id }
    public var isArchived: Bool { userTune.archivedAt != nil }
    public var catalogEntry: CatalogEntry { CatalogEntry(tune: tune, userTune: userTune) }
}

/// A live list and its tunes in stored order, archived ones included.
public struct ListContents: Hashable, Sendable {
    public let list: TuneList
    public let entries: [ListEntry]

    /// The list and every item whose tune is live, or nil when the list is gone.
    nonisolated static func fetch(_ db: Database, listID: String) throws -> ListContents? {
        guard let list = try TuneList.fetchOne(db, key: listID), list.deletedAt == nil else { return nil }
        let items = activeByPosition(try ListItem.filter(ListItem.CodingKeys.listID == listID).fetchAll(db))
        let userTunes = try UserTune.fetchAll(db, keys: items.map(\.userTuneID))
        let userTunesByID = Dictionary(userTunes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tunes = try Tune.fetchAll(db, keys: userTunes.map(\.tuneID))
        let tunesByID = Dictionary(tunes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tuneIDs = tunes.map(\.id)
        let recordings = Dictionary(
            grouping: activeByPosition(
                try Recording.filter(tuneIDs.contains(Recording.CodingKeys.tuneID)).fetchAll(db)),
            by: \.tuneID)
        let links = Dictionary(
            grouping: activeByPosition(
                try RecordingLink.filter(tuneIDs.contains(RecordingLink.CodingKeys.tuneID)).fetchAll(db)),
            by: \.tuneID)
        let files = Dictionary(
            try RecordingFile.fetchAll(db, keys: recordings.values.joined().map(\.id)).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        let entries = items.compactMap { item -> ListEntry? in
            guard let userTune = userTunesByID[item.userTuneID], userTune.deletedAt == nil,
                let tune = tunesByID[userTune.tuneID], tune.deletedAt == nil
            else { return nil }
            let tuneRecordings = recordings[tune.id] ?? []
            return ListEntry(
                item: item, tune: tune, userTune: userTune, recordings: tuneRecordings,
                files: Dictionary(
                    uniqueKeysWithValues: tuneRecordings.compactMap { r in files[r.id].map { (r.id, $0) } }),
                links: links[tune.id] ?? [])
        }
        return ListContents(list: list, entries: entries)
    }

    /// Whether list screens show archived tunes, the setting every list shares. Anything but a
    /// stored true reads as off, as the web reads it.
    nonisolated static func showsArchived(in db: Database) -> Bool {
        do {
            return try MetaKey.listShowArchived.value(in: db, as: Bool.self) == true
        } catch {
            logger.error(
                "Setting \(MetaKey.listShowArchived.rawValue, privacy: .public) could not be read, so it reads as off: \(error, privacy: .public)"
            )
            return false
        }
    }

    nonisolated private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "list")
}

extension [ListEntry] {
    /// The entries a list screen shows: every one when `showArchived`, else the unarchived ones.
    nonisolated func shown(showArchived: Bool) -> [ListEntry] {
        showArchived ? self : filter { !$0.isArchived }
    }
}

/// The list screen's state: the live list, the Show archived setting every list shares, the
/// musician's instruments, and the writes the screen makes, reorders shown at once.
@MainActor
@Observable
public final class ListModel {
    /// The screen's progress with its list.
    public enum Phase: Equatable {
        /// Nothing read yet, or a missing item waits for a sync, which the screen shows as
        /// silence.
        case loading
        case shown(ListContents)
        /// A confirmed delete is running, or has landed while the screen leaves. Holds the name,
        /// so the screen does not flash the list as gone on its way out.
        case deleting(name: String)
        case gone

        var isShown: Bool {
            if case .shown = self { true } else { false }
        }
    }

    /// Where a moved tune landed: its position, counting from 1, among `count` rows.
    public struct SpokenPlace: Equatable, Sendable {
        public let position: Int
        public let count: Int

        public init(position: Int, count: Int) {
            self.position = position
            self.count = count
        }
    }

    /// Said after a move, so a screen reader hears where the tune landed.
    public struct Announcement: Equatable {
        public let id: Int
        public let text: String
    }

    public let listID: String
    /// The last write failure, cleared by the next write.
    public private(set) var failure: String?
    /// The last move, for the screen to read out and to feel.
    public private(set) var announcement: Announcement?

    private let store: CrosstuneStore
    private let analytics: AnalyticsClient
    /// Where the reorders and removals made through this model are reported as made, when it is
    /// not the list's own screen.
    private let editSource: ActionSource?
    /// The list as last read: nil until read, `.some(nil)` once it is gone.
    private let contents: @MainActor @Sendable () -> ListContents??
    /// The sync the screen waits for before it calls a missing list gone.
    private let syncSinceOpen: SyncSinceOpen
    private let storedShowArchived: LiveQuery<Bool?>
    private let storedInstruments: LiveQuery<Set<String>?>
    private let storedPlayFirst: LiveQuery<String?>
    private var moves = PendingMoves()
    /// Counts each read of the list, so a settled move can tell whether a read has landed since.
    private var revision = 0
    private var deletingName: String?
    @ObservationIgnored private var removing: Set<String> = []
    @ObservationIgnored private var lastWrite: Task<Void, Never>?
    @ObservationIgnored private var following: Task<Void, Never>?
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "list")

    convenience init(
        store: CrosstuneStore, listID: String, analytics: AnalyticsClient = .noop, editSource: ActionSource? = nil,
        syncSinceOpen: SyncSinceOpen = SyncSinceOpen()
    ) {
        let query = LiveQuery<ListContents??>(store, initial: nil) { db in
            .some(try ListContents.fetch(db, listID: listID))
        }
        self.init(
            store: store, listID: listID, contents: { query.value }, analytics: analytics, editSource: editSource,
            syncSinceOpen: syncSinceOpen)
    }

    /// A model of list `listID` that shows `contents`, a read of the list that another owner
    /// keeps current, rather than reading the list again.
    ///
    /// - Parameter contents: The list as last read: nil until read, `.some(nil)` once it is gone.
    init(
        store: CrosstuneStore, listID: String, contents: @escaping @MainActor @Sendable () -> ListContents??,
        analytics: AnalyticsClient = .noop, editSource: ActionSource? = nil,
        syncSinceOpen: SyncSinceOpen = SyncSinceOpen()
    ) {
        self.store = store
        self.syncSinceOpen = syncSinceOpen
        syncSinceOpen.follow { contents().map { $0 != nil } }
        self.analytics = analytics
        self.editSource = editSource
        self.listID = listID
        self.contents = contents
        storedShowArchived = LiveQuery(store, initial: nil) { db in ListContents.showsArchived(in: db) }
        let settingsRow = settingsID(clerkUserID: store.userID)
        storedInstruments = LiveQuery(store, initial: nil) { db in
            guard let row = try UserSettings.fetchOne(db, key: settingsRow), row.deletedAt == nil else { return [] }
            return Set(row.instruments)
        }
        storedPlayFirst = LiveQuery(store, initial: nil) { db in
            CrosstuneCommands.storedPlayFirst(try UserSettings.fetchOne(db, key: settingsRow))
        }
        following = Task { [weak self] in
            for await value in Observations({ @MainActor in contents() }) {
                guard let self, case .some(let read) = value else { continue }
                revision += 1
                moves.retire(order: read?.entries.map(\.item.id) ?? [], revision: revision)
            }
        }
    }

    isolated deinit {
        following?.cancel()
    }

    public var phase: Phase {
        if let deletingName { return .deleting(name: deletingName) }
        switch contents() {
        case nil: return .loading
        case .some(nil): return syncSinceOpen.presence(foundLocally: false) == .gone ? .gone : .loading
        case .some(.some(let contents)): return .shown(contents)
        }
    }

    /// The list as last read, or nil while loading, deleting, or gone.
    public var list: TuneList? {
        if case .shown(let contents) = phase { return contents.list }
        return nil
    }

    /// Whether list screens show archived tunes. Nil until read.
    public var showArchived: Bool? { storedShowArchived.value }

    /// The instruments the musician plays, empty until read.
    public var instruments: Set<String> { storedInstruments.value ?? [] }

    /// Which version a row plays when a tune has both and none is pinned.
    public var playFirst: String { storedPlayFirst.value ?? UserSettings.defaultPlayFirst }

    /// Every tune in the list, archived included, in stored order with the moves in flight
    /// replayed.
    public var entries: [ListEntry] {
        guard case .shown(let contents) = phase else { return [] }
        let byID = Dictionary(contents.entries.map { ($0.item.id, $0) }, uniquingKeysWith: { first, _ in first })
        return moves.apply(to: contents.entries.map(\.item.id)).compactMap { byID[$0] }
    }

    /// The tunes the screen shows, in order: every entry, less archived ones unless shown.
    public var rows: [ListEntry] {
        entries.shown(showArchived: showArchived == true)
    }

    /// Sends a row where the menu says, among the rows on screen when it is chosen.
    func move(_ entry: ListEntry, to place: MovePlace) {
        let rows = rows
        guard let index = rows.firstIndex(where: { $0.id == entry.id }) else { return }
        move(from: index, to: place.destination(from: index, count: rows.count))
    }

    /// Moves the row at `from` to where the row at `to` is, among the rows on screen. `place`
    /// is where the tune lands in the rows its screen counts, by default every row of the list.
    public func move(from: Int, to: Int, spokenPlace place: SpokenPlace? = nil) {
        let rows = rows
        guard let move = ListMove(ids: rows.map(\.item.id), from: from, to: to) else { return }
        let landed = place ?? SpokenPlace(position: to + 1, count: rows.count)
        let said =
            "Moved \(rows[from].tune.title) to position \(groupedThousands(landed.position)) of \(groupedThousands(landed.count))"
        let spoken = Announcement(id: (announcement?.id ?? 0) + 1, text: said)
        announcement = spoken
        failure = nil
        let handle = moves.begin(move)
        let previous = lastWrite
        let listID = listID
        let store = store
        // Chained, so the store applies the moves in the order they were made, which is the
        // order they replay in.
        lastWrite = Task {
            await previous?.value
            do {
                try await Commands(store: store).moveItem(listID: listID, itemID: move.itemID, targetID: move.targetID)
            } catch {
                Self.logger.warning("A list move failed: \(error)")
                moves.drop(handle)
                // The tune is back where it was, so this move's announcement would still claim it moved.
                if announcement == spoken { announcement = nil }
                failure = failureMessage(error)
                return
            }
            analytics.send(.listReordered(listID: listID, source: editSource))
            // Taken before the read, or a read landing inside it would leave these two describing
            // different moments and neither able to retire the move.
            let shownRevision = revision
            guard let stored = try? await store.read({ db in try Self.storedOrder(db, listID: listID) }) else {
                // The write landed, so the store holds the move. With no read to say when the
                // screen catches up, following the store now beats waiting on an answer that is
                // not coming.
                moves.drop(handle)
                return
            }
            moves.settle(handle, revision: shownRevision, storedOrder: stored)
            if case .shown(let contents) = phase {
                moves.retire(order: contents.entries.map(\.item.id), revision: revision)
            }
        }
    }

    nonisolated private static func storedOrder(_ db: Database, listID: String) throws -> [String] {
        activeByPosition(try ListItem.filter(ListItem.CodingKeys.listID == listID).fetchAll(db)).map(\.id)
    }

    /// Takes a tune out of the list. A second press while the first is running does nothing.
    public func remove(_ entry: ListEntry) async {
        guard removing.insert(entry.item.id).inserted else { return }
        defer { removing.remove(entry.item.id) }
        if await run({ try await $0.removeFromList(entry.item.id) }) {
            analytics.send(.tunesRemovedFromList(listID: listID, count: 1, source: editSource))
        }
    }

    /// Shows or hides archived tunes on every list screen.
    public func setShowArchived(_ show: Bool) async {
        failure = nil
        do {
            try await store.setMeta(.listShowArchived, to: show)
        } catch {
            Self.logger.warning("Could not save the list archived setting: \(error)")
            failure = failureMessage(error)
        }
    }

    /// Deletes the list, its tunes staying in the catalog. True once the delete has landed, when
    /// the screen should leave.
    public func delete() async -> Bool {
        guard let name = list?.name, deletingName == nil else { return false }
        let size = entries.count
        deletingName = name
        let listID = listID
        let deleted = await run { try await $0.deleteList(listID) }
        if deleted {
            analytics.send(.listDeleted(listID: listID, count: size))
        } else {
            deletingName = nil
        }
        return deleted
    }

    /// Shows a failure from a write this screen started but that finished elsewhere, such as a
    /// picker that has closed.
    func report(_ message: String) {
        failure = message
    }

    @discardableResult
    private func run(_ write: (Commands) async throws -> Void) async -> Bool {
        failure = nil
        do {
            try await write(Commands(store: store))
            return true
        } catch {
            Self.logger.warning("A list screen write failed: \(error)")
            failure = failureMessage(error)
            return false
        }
    }
}
