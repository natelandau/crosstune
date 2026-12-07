import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDiagnostics
import CrosstuneStore
import OSLog
import Observation

private let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "account")

/// What this device kept for an account no one is signed in to, read from its own store, apart from
/// any signed-in account's, and removed only when the person confirms Delete. The account-deleted
/// screen and the Review of kept work each show one.
@MainActor
@Observable
final class KeptDataModel {
    let userID: String
    /// The recordings and scans `list` read, in the order the list shows them.
    private(set) var contents: [LocalOnlyItem] = []
    /// Whether the list has been read, so the screen never shows the empty form while it loads.
    private(set) var isLoaded = false
    /// Exports what the list shows, nil while there is nothing to export.
    private(set) var export: ExportDataModel?
    private(set) var failure: String?
    /// Why the kept data could not be listed, nil once it was. Delete is not offered then, since the
    /// folder may hold anything.
    private(set) var loadFailure: LoadFailure?
    private(set) var isDeleting = false
    /// True once another screen's Delete removed the data, so this screen leaves.
    private(set) var isRemoved = false
    /// Where the person's answer to Delete stands.
    private var deleteRequest = DeleteRequest.notAsked

    private enum DeleteRequest {
        case notAsked
        /// The confirmation shows.
        case confirmationShowing
        /// The confirmation closed, and neither Cancel nor the confirming button has run yet. The
        /// dialog may close before the confirming button's action runs, so the request holds
        /// until one of them does.
        case confirmationClosed
    }

    /// True while the confirmation shows. The dialog clears it as it closes, which keeps the
    /// request until Cancel or the confirming button runs.
    var isAskingToDelete: Bool {
        get { deleteRequest == .confirmationShowing }
        set {
            if newValue {
                deleteRequest = .confirmationShowing
            } else if deleteRequest == .confirmationShowing {
                deleteRequest = .confirmationClosed
            }
        }
    }
    /// Why ``load()`` could not list the kept data.
    enum LoadFailure: Equatable {
        /// A newer build wrote the folder, so only an update can read it.
        case writtenByNewerBuild
        case unreadable
    }

    /// Whether Delete may run: only once the list was read, so nothing goes unseen.
    var canDelete: Bool { isLoaded && loadFailure == nil && !isDeleting }

    @ObservationIgnored private var store: CrosstuneStore?
    /// Counts each load and each close, so a store that opens after the screen moved on is closed
    /// rather than kept.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let list: @Sendable (CrosstuneStore) async throws -> [LocalOnlyItem]
    @ObservationIgnored private let sharedItems: @MainActor (_ userID: String) -> SharedItems
    @ObservationIgnored private let open:
        @MainActor (_ userID: String, _ onClosedForRemoval: @escaping @MainActor (_ removed: Bool) -> Void)
            async throws -> CrosstuneStore?
    @ObservationIgnored private let remove: @MainActor (_ userID: String) async throws -> Void
    @ObservationIgnored private let close: @MainActor (CrosstuneStore) throws -> Void
    /// Where the export reports. Set before ``load()``, from the screen's environment.
    @ObservationIgnored var analytics: AnalyticsClient = .noop
    @ObservationIgnored var diagnostics: DiagnosticsClient = .noop

    /// - Parameters:
    ///   - list: Reads the recordings and scans the screen shows from the kept store.
    ///   - sharedItems: Reads what was shared into the app for the user and not yet added, which
    ///     Delete removes too, so the screen lists it after the store's own items and Export
    ///     takes it.
    ///   - open: Opens what this device kept for the user, nil when nothing is kept. The closure it
    ///     gets runs once a removal another screen asked for closed the store, with whether the
    ///     data is gone.
    ///   - remove: Removes it all, once the person chose Delete.
    ///   - close: Closes a store `open` gave, so `remove` may proceed.
    init(
        userID: String, list: @escaping @Sendable (CrosstuneStore) async throws -> [LocalOnlyItem],
        sharedItems: @escaping @MainActor (_ userID: String) -> SharedItems = { _ in .empty },
        open:
            @escaping @MainActor (
                _ userID: String, _ onClosedForRemoval: @escaping @MainActor (_ removed: Bool) -> Void
            ) async throws -> CrosstuneStore?,
        remove: @escaping @MainActor (_ userID: String) async throws -> Void,
        close: @escaping @MainActor (CrosstuneStore) throws -> Void = { try $0.close() }
    ) {
        self.userID = userID
        self.list = list
        self.sharedItems = sharedItems
        self.open = open
        self.remove = remove
        self.close = close
    }

    /// Opens the kept store and lists what it holds. A store that cannot be opened or read lists
    /// nothing and says why in ``loadFailure``, which only a list that reads clears, so Delete is
    /// never offered while a folder that failed is read again.
    func load() async {
        closeStore()
        let loadGeneration = generation
        var shared = SharedItems.empty
        do {
            let opened = try await open(userID) { [weak self] removed in self?.storeClosedForRemoval(removed: removed) }
            guard loadGeneration == generation, !Task.isCancelled else {
                if let opened { closeOpened(opened) }
                return
            }
            store = opened
            let listed = if let opened { try await list(opened) } else { [LocalOnlyItem]() }
            // A removal from another screen may have closed the store while it was read.
            guard loadGeneration == generation else { return }
            shared = sharedItems(userID)
            contents = listed + shared.listed
            loadFailure = nil
            failure = nil
        } catch {
            guard loadGeneration == generation else { return }
            logger.error("Kept data could not be listed: \(error, privacy: .private)")
            shared = sharedItems(userID)
            contents = shared.listed
            if error is CrosstuneStore.WrittenByNewerBuild {
                loadFailure = .writtenByNewerBuild
            } else {
                loadFailure = .unreadable
                failure = Self.failureText
            }
        }
        export =
            contents.isEmpty
            ? nil
            : ExportDataModel(
                exporter: .localOnly(store, shared: shared.exported), analytics: analytics, diagnostics: diagnostics)
        isLoaded = true
    }

    /// Asks the person to confirm Delete, since nothing else holds what it removes.
    func askToDelete() {
        deleteRequest = .confirmationShowing
    }

    /// Keeps everything, as the person chose Cancel.
    func cancelDelete() {
        deleteRequest = .notAsked
    }

    /// Removes everything kept for the account, once the person confirmed, after closing its store. A
    /// failure is shown, and the list is read again unless the screen left meanwhile.
    ///
    /// - Returns: Whether the data is gone. False, with nothing removed, when no one confirmed.
    func confirmDelete() async -> Bool {
        guard deleteRequest != .notAsked, canDelete else { return false }
        deleteRequest = .notAsked
        return await delete()
    }

    private func delete() async -> Bool {
        isDeleting = true
        failure = nil
        defer { isDeleting = false }
        export?.cancel()
        export = nil
        closeStore()
        let deleteGeneration = generation
        do {
            try await remove(userID)
            contents = []
            return true
        } catch {
            logger.error("Kept data could not be removed: \(error, privacy: .private)")
            if deleteGeneration == generation { await load() }
            // After the list is read again, which drops an earlier failure.
            failure = Self.failureText
            return false
        }
    }

    /// What a failure here shows: never the error's own words, which can name another account's
    /// folder.
    private static let failureText = CatalogModel.actionFailed

    /// Closes the kept store, and one still opening once it opens. Call when the screen leaves.
    func closeStore() {
        generation += 1
        guard let store else { return }
        self.store = nil
        closeOpened(store)
    }

    /// Lets go of a store the session closed for a removal another screen asked for: leaves when
    /// the data is gone, and lists it again when the removal failed.
    private func storeClosedForRemoval(removed: Bool) {
        generation += 1
        store = nil
        export?.cancel()
        export = nil
        guard removed else {
            Task { await load() }
            return
        }
        contents = []
        isRemoved = true
    }

    private func closeOpened(_ store: CrosstuneStore) {
        do {
            try close(store)
        } catch {
            logger.error("A kept store did not close: \(error, privacy: .private)")
        }
    }
}
