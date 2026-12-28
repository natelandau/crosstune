import AuthenticationServices
import ClerkKit
import CrosstuneAPI
import CrosstuneAnalytics
import CrosstuneDiagnostics
import CrosstuneExport
import CrosstuneStore
import CrosstuneSync
import Foundation
import GRDB
import Network
import Observation
import OpenAPIRuntime
import OpenAPIURLSession
import Synchronization
import os

private let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "account")

/// Who the app is open for, their on-device store and its sync, and whether the API still
/// accepts their session.
@MainActor
@Observable
public final class AccountSession {
    /// How long launch waits for Clerk before opening on the remembered user, as the web
    /// client's `CLERK_LOAD_GRACE_MS` does.
    public static let loadGrace: Duration = .seconds(5)

    public enum Phase: Equatable, Sendable {
        /// Clerk is loading and the grace period has not run out.
        case loading
        case signedOut
        /// Open for this user. `confirmed` is false while Clerk has not loaded, so requests
        /// wait and only local data is shown.
        case signedIn(userID: String, confirmed: Bool)
        /// Open with no account, on the device catalog, after the person chose Start.
        case device
    }

    /// Why the store did not open.
    public enum StoreFailure: Equatable, Sendable {
        /// Opening failed, with the reason to show.
        case couldNotOpen(String)
        /// A newer build wrote the device catalog, so this one opens nothing until it is updated.
        case updateRequired
    }

    /// Why the app cannot sign out or delete the account right now.
    public enum LeaveError: LocalizedError, Equatable {
        /// Clerk cannot reach its servers, so it cannot end the session.
        case offline
        /// The device catalog's copy into the account has changes the API has not received.
        case unsyncedChanges
        /// Deleting the account failed before the API confirmed it, so nothing changed.
        case deleteFailed
        /// No answer from the API says whether the delete went through.
        case deleteUnconfirmed
        /// Apple did not confirm the account, so the delete was never sent.
        case appleNotConfirmed
        /// The device catalog's copy into this account is unfinished and the catalog cannot be
        /// opened, as when a newer build wrote it, so what the account still lacks is unknown.
        case deviceCatalogUnreadable

        public static let offlineMessage = "This needs a connection."
        public static let unsyncedChangesMessage = "Some changes have not synced yet. Try again once they have."
        public static let deleteFailedMessage = "Your account was not deleted. Nothing was changed. Try again."
        public static let deleteUnconfirmedMessage =
            "The delete could not be confirmed, so your account may already be deleted. Check your connection and try again."
        public static let appleNotConfirmedMessage = "Your account was not deleted. Confirm with Apple to delete it."

        public var errorDescription: String? {
            switch self {
            case .offline: Self.offlineMessage
            case .unsyncedChanges: Self.unsyncedChangesMessage
            case .deleteFailed: Self.deleteFailedMessage
            case .deleteUnconfirmed: Self.deleteUnconfirmedMessage
            case .appleNotConfirmed: Self.appleNotConfirmedMessage
            // The account view words this refusal itself, naming the device.
            case .deviceCatalogUnreadable: nil
            }
        }
    }

    /// True once the API has refused the session even with a fresh token, until a sync run
    /// lands again.
    public private(set) var needsSignIn = false

    /// True once the API has refused this build as too old. The app then runs as if offline
    /// until it is updated: edits queue and nothing is sent. Never kept across launches.
    public var updateRequired: Bool { updatePrompt.isRequired }

    /// Whether the prompt to update is showing. Settable, so an alert can dismiss it.
    public var showsUpdatePrompt: Bool {
        get { updatePrompt.isShowing }
        set { updatePrompt.isShowing = newValue }
    }

    private var updatePrompt = UpdatePromptSchedule()

    /// Whether the device has a network path. Clerk restores its user from its cache with no
    /// network, so a loaded Clerk alone does not mean the app can reach it.
    public private(set) var hasNetwork = true

    /// The open catalog: the signed-in user's, or the device catalog without an account. Nil while
    /// neither is open, or when it failed to open.
    public private(set) var store: CrosstuneStore?
    /// The ID of the last store that opened. It stays while none is open.
    @ObservationIgnored private var lastOpenedUserID: String?
    /// How many times the catalog of an account gave way to another catalog. The screens of a catalog take
    /// it as their identity, so none of them can keep what the person of the account before gave.
    ///
    /// The same account that opens again leaves it, and so does an account that takes the place of the
    /// device catalog: both belong to the same person.
    public private(set) var accountChangeCount = 0
    /// Why the store did not open.
    public private(set) var storeFailure: StoreFailure?

    /// Whether the person chose to use the app without an account. Kept across launches, so the
    /// app opens on the device catalog again. A Clerk user wins over it.
    private var startedWithoutAccount: Bool {
        didSet { remembered.startedWithoutAccount = startedWithoutAccount }
    }

    /// Where a sign-in from the device catalog stands, nil when none is under way. See
    /// ``DeviceSignInStep``.
    public internal(set) var deviceSignIn: DeviceSignInStep? {
        didSet {
            identifyPurchasesIfDecided()
            sendDeviceReadsIfDecided()
        }
    }
    /// The copy of the device catalog into the signed-in account, nil when there is none.
    @ObservationIgnored var deviceCopy: DeviceCopy?

    /// Names the signed-in account to the App Store's purchase client, so a purchase or restore
    /// lands on it. Set by the app, which holds the purchase client. The session calls it as an
    /// account's store opens, but never while a device catalog may still go into that account
    /// without the person's choice: naming the account moves a purchase made without one.
    public var identifyPurchases: (@MainActor (_ userID: String) async -> Void)?
    /// The account last named through ``identifyPurchases``, and the call naming it.
    @ObservationIgnored private var purchaseIdentity: (userID: String, task: Task<Void, Never>)?
    /// The account whose session already moved what the device catalog left in the share
    /// extension's folder.
    @ObservationIgnored private var sharedItemsMovedInto: String?

    /// Restores App Store purchases into the signed-in account, and says whether the store
    /// answered. Set by the app, which holds the purchase client.
    public var restorePurchases: (@MainActor () async -> Bool)?

    /// Tells the purchase client the account signed out, so nothing sells to it any more. Set by
    /// the app, which holds the purchase client.
    public var signOutOfPurchases: (@MainActor () async -> Void)?

    /// Moves what the app holds for the device catalog, such as items shared to it, into the
    /// account of the user named, and says whether nothing is left behind. Set by the app.
    public var moveDeviceSharedItems: (@MainActor (_ accountUserID: String) async -> Bool)?

    /// The deleted account whose screen shows now, in the launch that found the deletion while
    /// that account was signed in, until someone signs in, or the person deletes what it left or
    /// closes the screen. Its folder waits, marked, so after a restart or Close the screen is
    /// reached from the signed-out page.
    public private(set) var accountDeletedScreenUserID: String?

    /// True while no one is signed in after a sign-in Clerk confirmed during this launch, whether
    /// a sign-out, an ended session, or a deletion ended it. Never kept, so a signed-out launch
    /// reads as a return, not a sign-out. Computed from the phase, so it holds in the same update
    /// the phase leaves the sign-in.
    public var signedOutThisLaunch: Bool {
        if case .signedIn = phase { return false }
        return confirmedSignInThisLaunch
    }

    /// Whether Clerk confirmed a sign-in during this launch. A remembered user shown before Clerk
    /// loads never counts.
    private var confirmedSignInThisLaunch = false

    /// A deleted account's user, signed out on this device even while Clerk still holds a
    /// session for it, so a failed sign-out never reopens a store for an account that is gone.
    /// Kept across launches, since Clerk can restore that user from its cache, and a user
    /// identified again would bring back the analytics person the API deletes.
    private var signedOutUserID: String? {
        didSet { remembered.deletedUserID = signedOutUserID }
    }

    /// Find recordings over the public route while the app is open on the device catalog, which
    /// has no sync engine to search through. Nil with an account, whose sync engine searches.
    public var searchWithoutAccount: PublicSearch? { isDevice ? publicSearch : nil }

    /// Whether the open catalog syncs with an account. The device catalog never does.
    public var hasSync: Bool { !isDevice }

    private var publicSearch: PublicSearch {
        if let made = madePublicSearch { return made }
        let made = PublicSearch(
            client: .crosstunePublic(
                origin: apiOrigin, clientVersion: clientVersion,
                onUpdateRequired: { [weak self] in await self?.updateRequiredByServer() }, transport: services.transport
            ),
            installID: { PublicSearch.installID(in: .standard) },
            hasNetwork: { [weak self] in self?.hasNetwork ?? true })
        madePublicSearch = made
        return made
    }
    @ObservationIgnored private var madePublicSearch: PublicSearch?

    /// Reads the photos, texts, and playlists of an import, for the account or without one. Nil while
    /// neither is open, and until the person has chosen what a sign-in does with the device catalog.
    public var importService: (any ImportService)? {
        switch phase {
        case .loading, .signedOut: nil
        case .device: publicImport
        case .signedIn(let userID, _): deviceSignIn?.isBeforeChoice == true ? nil : accountImport(for: userID)
        }
    }

    private var publicImport: PublicImportAPI {
        if let madePublicImport { return madePublicImport }
        let client = { [weak self, apiOrigin, clientVersion] (transport: any ClientTransport) in
            CrosstuneAPI.Client.crosstunePublic(
                origin: apiOrigin, clientVersion: clientVersion,
                onUpdateRequired: { [weak self] in await self?.updateRequiredByServer() }, sendsOnce: true,
                transport: transport)
        }
        let made = PublicImportAPI(
            client: client(services.transport), readClient: client(services.readTransport ?? services.transport),
            installID: { PublicSearch.installID(in: .standard) }, deviceReads: services.deviceReads,
            isPremium: { [weak self] in await self?.hasDevicePremium() ?? false },
            isOffline: { [weak self] in self?.isOffline ?? true })
        madePublicImport = made
        return made
    }
    @ObservationIgnored private var madePublicImport: PublicImportAPI?

    private func accountImport(for userID: String) -> AccountImportAPI {
        if let madeAccountImport, madeAccountImport.userID == userID { return madeAccountImport.api }
        let made = AccountImportAPI(
            client: makeClient(for: userID, sendsOnce: true),
            readClient: makeClient(for: userID, transport: services.readTransport, sendsOnce: true),
            userID: userID, deviceReads: services.deviceReads,
            isOffline: { [weak self] in self?.isOffline ?? true })
        madeAccountImport = (userID, made)
        return made
    }
    @ObservationIgnored private var madeAccountImport: (userID: String, api: AccountImportAPI)?

    /// Whether the device catalog holds a Premium purchase that still counts. A catalog that cannot
    /// be read counts as free.
    private func hasDevicePremium() async -> Bool {
        guard let store, store.isDevice else { return false }
        do {
            return try await store.read { try Plan.read($0, now: Date()).kind == .premium }
        } catch {
            logger.error("The plan of this device was not read: \(error, privacy: .private)")
            return false
        }
    }

    /// Keeps the open store in step with the API. Nil while no store is open.
    public var syncEngine: SyncEngine? { sync?.engine }

    /// Makes the API client for `userID`'s requests: one per open store, and one per account delete.
    /// A request the API refuses even with a fresh token sets ``needsSignIn``.
    /// `transport` replaces the session's own, and `sendsOnce` sends each request that has a body
    /// one time, unless it is a PUT.
    private func makeClient(
        for userID: String, transport: (any ClientTransport)? = nil, sendsOnce: Bool = false
    ) -> CrosstuneAPI.Client {
        Self.makeClient(
            origin: apiOrigin,
            userID: userID,
            tokens: services.tokens,
            savedTokens: services.savedTokens,
            clientVersion: clientVersion,
            analytics: analytics,
            diagnostics: diagnostics,
            sendsOnce: sendsOnce,
            transport: transport ?? services.transport,
            onUnauthorized: { [weak self] in await self?.sessionRejected(userID) },
            onAccountDeleted: { [weak self] in await self?.startDeletionReport(of: userID) },
            // Awaited, so the run that met the refusal already reads offline when it fails.
            onUpdateRequired: { [weak self] in await self?.updateRequiredByServer() }
        )
    }

    /// An API client that sends only `userID`'s token and saves each new one it sends to `savedTokens`,
    /// reports a created account to `analytics`, and notes each server error for `diagnostics`.
    /// `sendsOnce` sends each request that has a body one time, unless it is a PUT.
    /// `transport` replaces URLSession in tests.
    static func makeClient(
        origin: URL,
        userID: String,
        tokens: any TokenProvider,
        savedTokens: any SessionTokenStore,
        clientVersion: String,
        analytics: AnalyticsClient,
        diagnostics: DiagnosticsClient = .noop,
        sendsOnce: Bool = false,
        transport: any ClientTransport = URLSessionTransport.crosstune,
        onUnauthorized: @escaping @Sendable () async -> Void,
        onAccountDeleted: @escaping @Sendable () async -> Void,
        onUpdateRequired: @escaping @Sendable () async -> Void
    ) -> CrosstuneAPI.Client {
        let lastSaved = Mutex<String?>(nil)
        return .crosstune(
            origin: origin, userID: userID, tokens: tokens, clientVersion: clientVersion,
            onUnauthorized: onUnauthorized, onAccountDeleted: onAccountDeleted,
            onAccountCreated: { analytics.send(.accountCreated) },
            onUpdateRequired: onUpdateRequired,
            onServerError: { diagnostics.serverError(status: $0, traceID: $1) },
            onTokenSent: { token in
                // A token is reused for many requests, and each Keychain write is a system call.
                guard lastSaved.withLock({ $0 != token }) else { return }
                // The request goes on without it: a missing token only limits what the app can
                // check about this account after it signs out.
                do {
                    try savedTokens.save(token, for: userID)
                    lastSaved.withLock { $0 = token }
                } catch {
                    logger.error("The session token was not saved: \(error, privacy: .private)")
                }
            },
            sendsOnce: sendsOnce, transport: transport)
    }

    private let services: SessionServices
    private let remembered: RememberedUser
    let storeRoot: URL
    private let apiOrigin: URL
    private let clientVersion: String
    private let storageOrigin: URL?
    private var graceElapsed = false
    private var sync: SessionSync?
    @ObservationIgnored private var isActive: Bool?
    /// Stores still closing, by user ID, so a folder never has two open at once.
    private let closing = TasksByUser()
    /// The user whose store is opening, once their previous one has closed.
    @ObservationIgnored private var opening: String?
    /// Opens still under way, by user ID, so a folder is never deleted or opened twice while
    /// one runs. Each carries a number so only the latest open for a user clears its entry.
    @ObservationIgnored private var opens: [String: (number: Int, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private var openCount = 0
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    /// The launch's removal of saved tokens whose folders are gone, for tests to wait for.
    @ObservationIgnored private(set) var savedTokenCleanup: Task<Void, Never>?
    /// The latest report that an account is gone, for tests to wait for.
    @ObservationIgnored private(set) var deletionReportTask: Task<Void, Never>?
    /// True while this device is deleting the account or forgetting a deleted one.
    @ObservationIgnored private var isLeavingDeleted = false
    /// The deleted check under way, which a second call waits for.
    @ObservationIgnored private var keptAccountsCheck: Task<Void, Never>?
    /// The stores ``openKeptStore(of:onClosedForRemoval:)`` gave out for each user and are not yet
    /// closed, so a removal closes every one another window still reads before the folder goes.
    @ObservationIgnored private var keptStores: [String: [KeptStore]] = [:]
    /// The opens of kept stores under way for each user, oldest first. Each waits for the one before
    /// it, so two screens never recover one store at once, and a removal waits for them all.
    @ObservationIgnored private var keptOpens: [String: [(number: Int, task: Task<CrosstuneStore?, any Error>)]] = [:]
    @ObservationIgnored private var keptOpenCount = 0
    /// The work each newly opened session store gets, such as capture recovery, by user ID. A close
    /// or a later open of that user's store waits for it.
    private let recovering = TasksByUser()
    /// The deleted mark being written to each user's folder, which a clear of that folder waits for.
    private let marking = TasksByUser()
    /// The sign-in sweep's clear of each user's folder under way, which an open of that user's
    /// store waits for, so no folder moves to trash under an open store.
    private let folderClears = TasksByUser()
    /// The sign-out under way. `hasEndedSession` is true once Clerk ended the session it is for, so
    /// a later call is for a new one.
    @ObservationIgnored private var signingOut: (userID: String, hasEndedSession: Bool, task: Task<Void, any Error>)?
    /// The user a sign-out or deletion under way ends the analytics person of, so a change of
    /// Clerk's user meanwhile leaves the reset to it, which sends its event first. Nil again once
    /// someone signs in: their person is theirs, and ends with their session.
    @ObservationIgnored private var leavingPerson: LeavingPerson?
    /// The sign-out that is checking and deleting a user's folder. It never waits for a store to
    /// open or close, so both can wait for it.
    @ObservationIgnored private var leaving: (userID: String, task: Task<Void, any Error>)?
    /// Whether a sync of the open store has identified the person with the API's usage.
    @ObservationIgnored private var syncedUsageReported = false
    @ObservationIgnored private let analytics: AnalyticsClient
    @ObservationIgnored let diagnostics: DiagnosticsClient
    @ObservationIgnored private var identity: AnalyticsIdentity
    @ObservationIgnored let storeOpened: @MainActor (CrosstuneStore) async -> Void
    @ObservationIgnored private let uploads: any RecordingUploadTransport
    @ObservationIgnored private let holdBackgroundTime: BackgroundTimeHolder

    /// - Parameters:
    ///   - apiOrigin: Where the API is served.
    ///   - clientVersion: The app's version, sent with every request.
    ///   - storageOrigin: Where a storage URL the API signs as a bare path resolves. Only a
    ///     local API signs those; see ``LiveSyncAPI``.
    ///   - analytics: Where sign-in, sign-out, and deletion are reported.
    ///   - diagnostics: Where persistent failures are reported for crash reporting.
    ///   - deviceSettings: The settings this device keeps outside the store, which the person
    ///     carries beside the synced ones.
    ///   - assistiveTech: The assistive features the device has on, which the person carries.
    ///   - uploads: Sends recording uploads as tasks that outlive the app.
    ///   - holdBackgroundTime: Keeps the app running while a sync or upload run that is in flight
    ///     in the background finishes.
    ///   - storeOpened: Work to start each time a user's store opens, each time a sign-in opens the
    ///     device catalog to copy it, and each time a screen opens a kept store. The session's store
    ///     runs it in the background, and the copy and the kept store wait for it.
    public convenience init(
        publishableKey: String, apiOrigin: URL, clientVersion: String, storageOrigin: URL? = nil,
        remembered: RememberedUser = RememberedUser(), storeRoot: URL = CrosstuneStore.defaultRoot,
        analytics: AnalyticsClient = .noop, diagnostics: DiagnosticsClient = .noop,
        deviceSettings: @escaping @MainActor () -> [SettingChange] = { [] },
        assistiveTech: @escaping @MainActor () -> [AssistiveTechnology]? = { nil },
        uploads: any RecordingUploadTransport = BackgroundUploadSession.shared,
        holdBackgroundTime: @escaping BackgroundTimeHolder,
        storeOpened: @escaping @MainActor (CrosstuneStore) async -> Void = { _ in }
    ) {
        Clerk.configure(publishableKey: publishableKey)
        self.init(
            services: .live, apiOrigin: apiOrigin, clientVersion: clientVersion, storageOrigin: storageOrigin,
            remembered: remembered, storeRoot: storeRoot, analytics: analytics, diagnostics: diagnostics,
            deviceSettings: deviceSettings, assistiveTech: assistiveTech, uploads: uploads,
            holdBackgroundTime: holdBackgroundTime, storeOpened: storeOpened)
    }

    /// Makes a session on `services`, which a test replaces.
    init(
        services: SessionServices, apiOrigin: URL, clientVersion: String, storageOrigin: URL?,
        remembered: RememberedUser, storeRoot: URL, analytics: AnalyticsClient, diagnostics: DiagnosticsClient,
        deviceSettings: @escaping @MainActor () -> [SettingChange],
        assistiveTech: @escaping @MainActor () -> [AssistiveTechnology]?,
        uploads: any RecordingUploadTransport, holdBackgroundTime: @escaping BackgroundTimeHolder,
        storeOpened: @escaping @MainActor (CrosstuneStore) async -> Void
    ) {
        self.services = services
        self.analytics = analytics
        self.storeOpened = storeOpened
        self.uploads = uploads
        self.holdBackgroundTime = holdBackgroundTime
        self.diagnostics = diagnostics
        identity = AnalyticsIdentity(analytics: analytics, deviceSettings: deviceSettings, assistiveTech: assistiveTech)
        self.remembered = remembered
        signedOutUserID = remembered.deletedUserID
        startedWithoutAccount = remembered.startedWithoutAccount
        self.storeRoot = storeRoot
        self.apiOrigin = apiOrigin
        self.clientVersion = clientVersion
        self.storageOrigin = storageOrigin
        // A signed-out launch never sweeps other users' folders, so a sign-out's deletion that a
        // quit interrupted, and a delete the person confirmed that did not finish, end here.
        CrosstuneStore.finishInterruptedClears(root: storeRoot)
        savedTokenCleanup = Task { [storeRoot, savedTokens = services.savedTokens] in
            await Self.removeSavedTokensWithoutFoldersOffMainActor(root: storeRoot, savedTokens: savedTokens)
        }
        Task { [weak self] in
            try? await Task.sleep(for: Self.loadGrace)
            self?.graceElapsed = true
        }
        guard services.watchesNetwork else { return }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let hasNetwork = path.status == .satisfied
            Task { @MainActor in
                self?.hasNetwork = hasNetwork
                self?.connectivityChanged()
            }
        }
        pathMonitor.start(queue: .main)
    }

    isolated deinit {
        pathMonitor.cancel()
    }

    public var phase: Phase {
        Self.phase(
            clerkLoaded: services.account.isLoaded,
            clerkUserID: services.account.user?.id,
            rememberedUserID: remembered.userID,
            graceElapsed: graceElapsed,
            signedOutUserID: signedOutUserID,
            startedWithoutAccount: startedWithoutAccount
        )
    }

    /// Whether the app is open with no account, on the device catalog.
    public var isDevice: Bool { phase == .device }

    /// Whether this device holds a device catalog, opened or not. Reads the disk on each access
    /// and is not observed, so no view may bind to it.
    public var deviceCatalogExists: Bool { DeviceCatalog.exists(root: storeRoot) }

    /// Opens the app with no account, on the device catalog, and remembers the choice for the
    /// next launch. Call when the person chooses Start. Does nothing while someone is signed in,
    /// whose account wins over the device catalog.
    public func start() {
        if case .signedIn = phase { return }
        startedWithoutAccount = true
        phaseChanged()
    }

    /// The signed-in Clerk user, for views that watch it change.
    public var clerkUserID: String? { services.account.user?.id }

    /// Whether the signed-in Clerk user is a test account, for views that watch it change.
    public var clerkTestAccount: Bool? { services.account.user?.isTestAccount }

    /// Call when ``clerkTestAccount`` changes. A change that comes with a new user is left to
    /// ``clerkUserChanged()``, which identifies that user.
    public func clerkTestAccountChanged() {
        guard let user = services.account.user, user.id == remembered.userID, let testAccount = user.isTestAccount
        else { return }
        identity.testAccountChanged(userID: user.id, to: testAccount)
    }

    /// The signed-in user's email, from Clerk's cache when offline. Nil until Clerk loads.
    public var email: String? { Clerk.shared.user?.primaryEmailAddress?.emailAddress }

    /// The signed-in user's first and last name, nil when the account has neither.
    public var name: String? {
        let parts = [Clerk.shared.user?.firstName, Clerk.shared.user?.lastName].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// True while Apple's sheet is up for an account delete, before anything is sent.
    public private(set) var isConfirmingWithApple = false

    /// True when the signed-in user has Sign in with Apple linked, so deleting the account
    /// also asks Apple for a code the API uses to revoke Crosstune's access.
    public var hasAppleSignIn: Bool {
        Clerk.shared.user?.externalAccounts.contains { $0.provider == "oauth_apple" } ?? false
    }

    /// True when Clerk cannot reach its servers, no network or Clerk not loaded, or while an
    /// update is required. Requests wait, and sign-out is disabled.
    public var isOffline: Bool { Self.isOffline(phase: phase, hasNetwork: hasNetwork, updateRequired: updateRequired) }

    /// Records the signed-in user, or forgets them on sign-out. Call when Clerk's user changes.
    public func clerkUserChanged() {
        guard services.account.isLoaded else { return }
        let user = services.account.user
        if let signedInID = user?.id, signedInID != signedOutUserID { releaseLeavingPerson(to: signedInID) }
        let userID = Self.follow(
            clerkUserID: user?.id, signedUpAt: user?.createdAt, testAccount: user?.isTestAccount,
            isLeaving: leavingPerson != nil, signedOutUserID: &signedOutUserID, remembered: remembered,
            identity: &identity)
        identifyWithStorageUsage()
        if userID == nil {
            needsSignIn = false
        } else {
            accountDeletedScreenUserID = nil
        }
    }

    /// The analytics person of a user who is leaving. A class, so a sign-out that ends after the same
    /// user signed in and started to leave again never lets go of the later departure's person.
    @MainActor
    private final class LeavingPerson {
        let userID: String
        /// How many of a sign-out and a deletion of the user are under way. The last one to end lets
        /// go of the person.
        var holders = 0
        /// Whether the person has been reset.
        var isEnded = false
        /// Whether the account is known to be deleted, so a sign-out under way can find its store
        /// closed and its folder gone.
        var isAccountDeleted = false

        init(userID: String) {
            self.userID = userID
        }
    }

    /// Call as a sign-out or deletion of `userID` starts, and ``stopLeavingPerson(_:)`` as it ends.
    private func holdLeavingPerson(of userID: String) -> LeavingPerson {
        let person =
            if let leavingPerson, leavingPerson.userID == userID { leavingPerson } else {
                LeavingPerson(userID: userID)
            }
        person.holders += 1
        leavingPerson = person
        return person
    }

    /// Hands analytics to whoever signed in, ending the leaving person first when nothing has yet.
    private func releaseLeavingPerson(to signedInID: String) {
        guard let leavingPerson, leavingPerson.isEnded || leavingPerson.userID != signedInID else { return }
        if !leavingPerson.isEnded { resetLeavingPerson() }
        // The sign-out or deletion that holds the person must not end them again.
        leavingPerson.isEnded = true
        self.leavingPerson = nil
    }

    private func resetLeavingPerson() {
        // A deletion sends its own event, once it knows the account is gone.
        if signingOut != nil, !isLeavingDeleted { analytics.send(.signedOut) }
        analytics.reset()
    }

    /// Call as a sign-out or deletion that holds `person` ends, however it ends. Catches up with a
    /// change of Clerk's user the view has not reported, then resets the person when Clerk let go of
    /// the user and nothing has reset it, as after a failed request that still signed out on this
    /// device.
    private func stopLeavingPerson(_ person: LeavingPerson) {
        if services.account.user?.id != remembered.userID { clerkUserChanged() }
        person.holders -= 1
        guard leavingPerson === person, person.holders == 0 else { return }
        if !person.isEnded, hasClerkLetGo(of: person.userID) { resetLeavingPerson() }
        leavingPerson = nil
    }

    private func hasClerkLetGo(of userID: String) -> Bool {
        services.account.isLoaded && services.account.user?.id != userID
    }

    /// Follows Clerk's user: drops the deleted-user mask once Clerk lets go of that user, keeps
    /// a masked user signed out and unidentified, reports the change to analytics, and remembers
    /// the result.
    ///
    /// - Returns: The user the app is open for, nil for none or a masked one.
    static func follow(
        clerkUserID: String?, signedUpAt: Date?, testAccount: Bool?, isLeaving: Bool,
        signedOutUserID: inout String?, remembered: RememberedUser, identity: inout AnalyticsIdentity
    ) -> String? {
        // Once Clerk has let go of the deleted user too, the local sign-out has nothing to cover.
        if clerkUserID != signedOutUserID { signedOutUserID = nil }
        let userID = clerkUserID == signedOutUserID ? nil : clerkUserID
        identity.userChanged(
            to: userID, from: remembered.userID, isLeaving: isLeaving, signedUpAt: signedUpAt,
            testAccount: testAccount)
        remembered.userID = userID
        return userID
    }

    /// The catalog size and storage use the user's person carries, from the open store. Both are
    /// nil until a sync has brought the API's usage: before then a new device's empty catalog
    /// is not the account's, and setting it would overwrite the person's size with nothing.
    static func storageUsage(in store: CrosstuneStore) async -> (
        catalogSize: Int?, storageUsed: Int64?, fieldsUsed: [TuneField]?, settings: [SettingChange]
    ) {
        guard let storage = try? await store.meta(.storage, as: StorageUsage.self) else { return (nil, nil, nil, []) }
        let tunes = try? await store.accountCounts().tunes
        let fields = try? await store.read { try fieldsUsed(in: $0) }
        let settings = (try? await store.read { try syncedSettings(in: $0) }) ?? []
        return (tunes, Int64(storage.usedBytes), fields, settings)
    }

    /// The settings the store holds a value for. A setting with no stored value is left out
    /// rather than guessed at.
    nonisolated static func syncedSettings(in db: Database) throws -> [SettingChange] {
        var settings: [SettingChange] = []
        if let row = try UserSettings.filter(UserSettings.CodingKeys.deletedAt == nil).fetchOne(db) {
            settings.append(.instruments(row.instruments))
            if let quality = AudioQuality(row.audioQuality) { settings.append(.audioQuality(quality)) }
            settings.append(.searchProviders(row.searchProviders.map { LinkService(rawValue: $0) ?? .other }))
            if let playFirst = PlayFirst(row.playFirst) { settings.append(.playFirst(playFirst)) }
            if let status = TuneStatus(row.newTuneStatus) { settings.append(.newTuneStatus(status)) }
            settings.append(.newTuneGenreSet(isFilled(row.newTuneGenre)))
            // One switch stands for both answers, and no answer is no.
            settings.append(.readListsWithAI(row.aiPhotosAllowed == true || row.aiTextAllowed == true))
        }
        if let keepsOffline = try? MetaKey.keepOffline.value(in: db, as: Bool.self) {
            settings.append(.downloadAll(keepsOffline))
        }
        return settings
    }

    /// The tune fields at least one live tune fills, in `TuneField` order. Status is left out:
    /// every tune has one, so it says nothing about which fields the musician uses.
    nonisolated static func fieldsUsed(in db: Database) throws -> [TuneField] {
        var used: Set<TuneField> = []
        let tunes = try Tune.filter(Tune.CodingKeys.deletedAt == nil).fetchCursor(db)
        while let tune = try tunes.next() {
            if !tune.title.isEmpty { used.insert(.title) }
            if !tune.alternateTitles.isEmpty { used.insert(.alternateTitles) }
            if !tune.modes.isEmpty { used.insert(.mode) }
            if tune.isCrooked { used.insert(.isCrooked) }
            for (field, value) in [
                (TuneField.key, tune.key), (.genre, tune.genre), (.tuneType, tune.tuneType),
                (.timeSignature, tune.timeSignature), (.partStructure, tune.partStructure),
                (.composer, tune.composer), (.lyrics, tune.lyrics),
            ] where isFilled(value) {
                used.insert(field)
            }
            for case .object(let entry) in tune.tunings.values {
                if case .string(let tuning) = entry["tuning"] ?? .null, isFilled(tuning) { used.insert(.tuning) }
                if case .integer = entry["capo"] ?? .null { used.insert(.capo) }
            }
        }
        let liveTunes = Tune.filter(Tune.CodingKeys.deletedAt == nil).select(Tune.CodingKeys.id)
        let userTunes = UserTune.filter(UserTune.CodingKeys.deletedAt == nil)
            .filter(liveTunes.contains(UserTune.CodingKeys.tuneID))
        let rows = try userTunes.fetchCursor(db)
        while let userTune = try rows.next() {
            for (field, value) in [
                (TuneField.notes, userTune.notes), (.learnedFrom, userTune.learnedFrom),
                (.learnedOn, userTune.learnedOn),
            ] where isFilled(value) {
                used.insert(field)
            }
        }
        return TuneField.allCases.filter(used.contains)
    }

    nonisolated private static func isFilled(_ value: String?) -> Bool {
        guard let value else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Sets the store's usage on the person once both Clerk's user and their store are known,
    /// whichever comes last.
    ///
    /// - Parameter carried: Called with whether the identify carried the API's usage.
    private func identifyWithStorageUsage(carried: @escaping @MainActor (Bool) -> Void = { _ in }) {
        guard case .signedIn(let userID, confirmed: true) = phase, let store, store.userID == userID else { return }
        let identity = identity
        Task { [weak self] in
            let sent = await identity.identify(userID: userID, withUsageIn: store) {
                self?.mayIdentify(userID) ?? false
            }
            carried(sent)
        }
    }

    /// A sign-out that ran meanwhile has reset the person; identifying again would revive it.
    private func mayIdentify(_ userID: String) -> Bool {
        guard leavingPerson == nil, case .signedIn(userID, confirmed: true) = phase else { return false }
        return true
    }

    /// Identifies the user with the store's usage, unless `canIdentify` refuses once it is read.
    /// The device's own settings go even before a sync, since the device always knows them.
    ///
    /// - Returns: Whether the identify carried the API's usage.
    static func identify(
        userID: String, withUsageIn store: CrosstuneStore, analytics: AnalyticsClient,
        deviceSettings: [SettingChange] = [], assistiveTech: [AssistiveTechnology]? = nil,
        canIdentify: @MainActor () -> Bool
    ) async -> Bool {
        let usage = await storageUsage(in: store)
        guard canIdentify() else { return false }
        analytics.identify(
            userID: userID, signedUpAt: nil, catalogSize: usage.catalogSize, storageUsed: usage.storageUsed,
            fieldsUsed: usage.fieldsUsed,
            settings: (usage.storageUsed == nil ? [] : usage.settings) + deviceSettings,
            assistiveTech: assistiveTech)
        return usage.storageUsed != nil
    }

    /// Whether a sync identifies the person with the store's usage: only one that stored it,
    /// since a returning device's store still holds its last session's, until one has.
    nonisolated static func identifiesAfterSync(storedUsage: Bool, reported: Bool) -> Bool {
        storedUsage && !reported
    }

    /// The first sync of a session that stores the API's usage, which a new device lacks and a
    /// returning one holds only from its last session, identifies the person again with it.
    private func syncLanded(in synced: CrosstuneStore, storedUsage: Bool) {
        needsSignIn = false
        deviceCopySynced(synced)
        guard Self.identifiesAfterSync(storedUsage: storedUsage, reported: syncedUsageReported),
            store === synced
        else { return }
        identifyWithStorageUsage { [weak self] carried in
            guard carried, let self, store === synced else { return }
            syncedUsageReported = true
        }
    }

    /// Called by the API client when the API refuses the session of `userID` twice. A late refusal of
    /// a user who left asks nothing of the one who is open.
    func sessionRejected(_ userID: String) {
        guard case .signedIn(userID, _) = phase else { return }
        needsSignIn = true
        stopWaitingForFirstPullIfBlocked()
    }

    /// Called by the API client when the API refuses this build. Asks for the update once and
    /// takes the app offline, so the run that met the refusal and every later one end without
    /// another request.
    func updateRequiredByServer() {
        if updatePrompt.refused(at: Date()) { connectivityChanged() }
        stopWaitingForFirstPullIfBlocked()
    }

    /// Shows the prompt to update.
    public func showUpdatePrompt() {
        updatePrompt.show(at: Date())
    }

    /// Reports whether the app is in the foreground, which syncs on return and gates the
    /// processing poll. Call whenever the app's scene phase changes.
    public func sceneActivityChanged(isActive: Bool) {
        self.isActive = isActive
        sync?.setActive(isActive)
        if isActive { updatePrompt.foregrounded(at: Date()) }
    }

    /// Opens the store of the user the app is open for, including a remembered user before
    /// Clerk loads, so the catalog shows offline. Call whenever `phase` changes.
    public func phaseChanged() {
        // Before any store opens, so the device catalog this releases can open again.
        endDeviceCopyUnlessSignedIn()
        switch phase {
        case .loading:
            break
        case .signedOut:
            closeStore()
        case .device:
            switchStore(to: CrosstuneStore.deviceStoreID)
        case .signedIn(let userID, let confirmed):
            switchStore(to: userID)
            if confirmed {
                if !confirmedSignInThisLaunch { confirmedSignInThisLaunch = true }
                deleteOtherFolders(keeping: userID)
                startDeviceCopy(into: userID)
                identifyPurchasesIfDecided()
            }
        }
        connectivityChanged()
    }

    private func switchStore(to userID: String) {
        guard store?.userID != userID, opening != userID else { return }
        closeStore()
        openStore(for: userID)
    }

    /// Finishes the writes the app still holds back, such as a speed change settling, before
    /// leaving checks what is unsynced and closes the store. Set by the app.
    public var settleBeforeLeaving: (@MainActor () async -> Void)?

    /// Called with the user's ID once they signed out or their account was deleted, so the app
    /// drops what else it holds for them. `consent` is the one their folder was cleared with: what
    /// was shared for them and not yet added goes only with `.personConfirmed`. Called too when a
    /// sign-out's request failed but Clerk let go of the user anyway, and never when only the
    /// session ended. Set by the app.
    public var userLeft: (@MainActor (_ userID: String, _ consent: ClearConsent) -> Void)?

    /// Reads what was shared into the app and not yet added, so a user with such items counts as
    /// kept and the screens that remove kept data list them. Set by the app.
    public var sharedItemsNotYetAdded = SharedItemsNotYetAdded.none

    /// Called with the user's ID once ``removeKeptData(of:)`` removed their folder,
    /// so the app drops what was shared for them and not yet added. Unlike ``userLeft``, the user
    /// left earlier, so what the app shows now, such as widget pages, belongs to someone else. Set
    /// by the app.
    public var keptDataRemoved: (@MainActor (_ userID: String) -> Void)?

    /// Why the session refused to open or remove what this device kept for a user.
    public enum KeptDataInUse: Error, Equatable, CustomStringConvertible {
        /// The user is signed in on this device, so their folder is in use.
        case signedIn(userID: String)
        /// The user's catalog is open or opening, as the device catalog's is in its phase.
        case storeInUse(userID: String)

        public var description: String {
            switch self {
            case .signedIn(let userID): "The kept data of \(userID) is in use: expected that user signed out."
            case .storeInUse(let userID): "The kept data of \(userID) is in use: expected its catalog closed."
            }
        }
    }

    /// A store ``openKeptStore(of:onClosedForRemoval:)`` gave out, and what to tell its screen when
    /// a removal another screen asked for closes it.
    private struct KeptStore {
        let store: CrosstuneStore
        let onClosedForRemoval: @MainActor (_ removed: Bool) -> Void
    }

    /// Opens what this device kept for `userID`, a user no one is signed in as, apart from the
    /// session's own store, for a screen that lists and exports it. The work every opened store gets
    /// runs first, then writes are locked, so nothing changes the folder while the screen shows it.
    /// Close the store with ``closeKeptStore(_:)``.
    ///
    /// - Parameter onClosedForRemoval: Called when ``removeKeptData(of:)``, asked by another screen,
    ///   closed the store, with whether the data is gone. Once called, the store is closed, and the
    ///   screen leaves when the data is gone or opens it again when it is not.
    /// - Returns: Nil when nothing is kept for `userID`.
    /// - Throws: ``KeptDataInUse`` while `userID` is signed in or their catalog is open,
    ///   ``CrosstuneStore/WrittenByNewerBuild`` for a folder this build cannot open, or the
    ///   store's own error.
    public func openKeptStore(
        of userID: String, onClosedForRemoval: @escaping @MainActor (_ removed: Bool) -> Void
    ) async throws -> CrosstuneStore? {
        // Registered before any wait, so a removal asked for meanwhile waits for this open.
        let previous = keptOpens[userID]?.last?.task
        keptOpenCount += 1
        let number = keptOpenCount
        let open = Task { [weak self] () async throws -> CrosstuneStore? in
            defer { self?.keptOpenEnded(number, of: userID) }
            _ = await previous?.result
            guard let self else { return nil }
            return try await openKeptStoreInTurn(of: userID, onClosedForRemoval: onClosedForRemoval)
        }
        keptOpens[userID, default: []].append((number, open))
        return try await open.value
    }

    /// The opens of `userID`'s kept store under way now.
    func keptOpensUnderWay(of userID: String) -> Int {
        keptOpens[userID]?.count ?? 0
    }

    private func keptOpenEnded(_ number: Int, of userID: String) {
        keptOpens[userID]?.removeAll { $0.number == number }
        if keptOpens[userID]?.isEmpty == true { keptOpens[userID] = nil }
    }

    private func openKeptStoreInTurn(
        of userID: String, onClosedForRemoval: @escaping @MainActor (_ removed: Bool) -> Void
    ) async throws -> CrosstuneStore? {
        try await waitUntilKeptDataIsFree(userID)
        guard try CrosstuneStore.accountUserIDs(root: storeRoot).contains(userID) else { return nil }
        let store = try await Self.openStore(userID: userID, root: storeRoot, diagnostics: diagnostics).get()
        // As for any store, so a capture a crash cut short and a file no row names are listed
        // before Delete can remove them.
        await storeOpened(store)
        do {
            try await store.lockWrites()
        } catch {
            do {
                try store.close()
            } catch let closeFailure {
                logger.error("A kept store did not close: \(closeFailure, privacy: .private)")
            }
            throw error
        }
        keptStores[userID, default: []].append(KeptStore(store: store, onClosedForRemoval: onClosedForRemoval))
        return store
    }

    /// Closes a store ``openKeptStore(of:onClosedForRemoval:)`` gave out. One a removal already
    /// closed is left as it is.
    ///
    /// - Throws: The store's own error when it could not close; it no longer counts as open.
    public func closeKeptStore(_ store: CrosstuneStore) throws {
        guard let index = keptStores[store.userID]?.firstIndex(where: { $0.store === store }) else { return }
        keptStores[store.userID]?.remove(at: index)
        if keptStores[store.userID]?.isEmpty == true { keptStores[store.userID] = nil }
        try store.close()
    }

    /// Leaves the account-deleted screen for the signed-out page, so another person can sign in.
    /// The folder stays marked, so the page's notice and Review still reach it.
    public func closeAccountDeletedScreen() {
        accountDeletedScreenUserID = nil
    }

    /// Removes what this device kept for `userID`, a deleted account or one no one is signed in
    /// to: the folder with everything in it, what was shared for it and not yet added, and its
    /// saved session token. Call once the person confirms on the screen that lists them, after
    /// closing the store that screen holds. Every store another screen holds for `userID` is closed
    /// first, and that screen told through its `onClosedForRemoval`.
    ///
    /// - Throws: ``KeptDataInUse`` while `userID` is signed in or their catalog is open, a store's
    ///   own error when another screen's store could not close, or the folder's own error when it
    ///   could not be removed. Nothing is removed then.
    public func removeKeptData(of userID: String) async throws {
        try await waitUntilKeptDataIsFree(userID)
        // An open still under way gives a store that is then closed below, so its screen leaves.
        while let open = keptOpens[userID]?.last?.task {
            _ = await open.result
            try await waitUntilKeptDataIsFree(userID)
        }
        let others = keptStores.removeValue(forKey: userID) ?? []
        var closed: [KeptStore] = []
        do {
            for other in others {
                try other.store.close()
                closed.append(other)
            }
            try CrosstuneStore.clear(userID: userID, root: storeRoot, consent: .personConfirmed)
        } catch {
            let stillOpen = others.filter { other in !closed.contains { $0.store === other.store } }
            if !stillOpen.isEmpty { keptStores[userID] = stillOpen }
            for screen in closed { screen.onClosedForRemoval(false) }
            throw error
        }
        for screen in closed { screen.onClosedForRemoval(true) }
        if accountDeletedScreenUserID == userID { accountDeletedScreenUserID = nil }
        keptDataRemoved?(userID)
        Self.removeSavedToken(of: userID, from: services.savedTokens)
    }

    /// Removes the session token saved for a user whose folder is gone, since it may carry their
    /// email and the deleted check asks only about kept folders. A failure is logged, not thrown:
    /// the folder is already gone, and the token only ever asks whether the account was deleted.
    nonisolated static func removeSavedToken(of userID: String, from savedTokens: any SessionTokenStore) {
        do {
            try savedTokens.remove(for: userID)
        } catch {
            logger.error("A saved session token was not removed with its folder: \(error, privacy: .private)")
        }
    }

    /// Removes each saved session token whose user has no folder. iOS keeps Keychain items when
    /// the app is deleted, so a reinstall finds tokens whose folders went with the app. A failure
    /// is logged, not thrown, as with ``removeSavedToken(of:from:)``, and removes nothing.
    @concurrent
    private nonisolated static func removeSavedTokensWithoutFoldersOffMainActor(
        root: URL, savedTokens: any SessionTokenStore
    ) async {
        removeSavedTokensWithoutFolders(root: root, savedTokens: savedTokens)
    }

    nonisolated static func removeSavedTokensWithoutFolders(root: URL, savedTokens: any SessionTokenStore) {
        let saved: Set<String>
        do {
            saved = try savedTokens.savedUserIDs()
        } catch {
            logger.error("Saved session tokens were not listed: \(error, privacy: .private)")
            return
        }
        // A failed listing says nothing about which folders exist, so every token stays.
        guard let withFolders = KeptAccounts.accountUserIDs(root: root) else { return }
        for userID in saved.subtracting(withFolders) { removeSavedToken(of: userID, from: savedTokens) }
    }

    /// Returns once no sign-out, open, or close of `userID`'s store is under way.
    ///
    /// - Throws: ``KeptDataInUse`` while `userID` is signed in or their catalog is open.
    private func waitUntilKeptDataIsFree(_ userID: String) async throws {
        try refuseKeptDataInUse(of: userID)
        _ = await leavingTask(for: userID)?.result
        for work in storeWork(for: userID) { await work.value }
        try refuseKeptDataInUse(of: userID)
    }

    private func refuseKeptDataInUse(of userID: String) throws {
        let refusal = Self.keptDataInUseRefusal(of: userID, phase: phase, openUserID: store?.userID, opening: opening)
        if let refusal { throw refusal }
    }

    /// Why `userID`'s kept data is in use, nil when it is free: they are signed in, or their store
    /// is open or still opening.
    nonisolated static func keptDataInUseRefusal(
        of userID: String, phase: Phase, openUserID: String?, opening: String?
    ) -> KeptDataInUse? {
        if case .signedIn(userID, _) = phase { return .signedIn(userID: userID) }
        if openUserID == userID || opening == userID { return .storeInUse(userID: userID) }
        return nil
    }

    /// The folders this device kept for accounts no one is signed in to, each holding something
    /// the person can review: a recording, scan, or recovered file the server lacks, or a deleted
    /// account's data. A folder an older build kept, with no saved token or deleted mark, is
    /// listed too, and so is every user with items shared into the app not yet added. A folder
    /// that holds only edits waiting to send is left out, and stays on disk for its next sign-in.
    /// Call it to say on the signed-out page what this device still holds, without naming whose
    /// it is.
    public func keptAccounts() async -> [KeptAccounts.Account] {
        let (root, inUse, shared) = (storeRoot, keptDataInUse(), sharedItemsNotYetAdded)
        return await Self.foldersHoldingFilesServerLacks(root: root, except: inUse, shared: shared)
    }

    @concurrent
    private static func foldersHoldingFilesServerLacks(
        root: URL, except: Set<String>, shared: SharedItemsNotYetAdded
    ) async -> [KeptAccounts.Account] {
        KeptAccounts.listHoldingFilesServerLacks(root: root, except: except, withSharedItems: shared.users())
    }

    /// Asks the person to prove they own this device, with `reason` in the system prompt. Call it
    /// before showing anything an account no one is signed in to left on this device.
    public func confirmDeviceOwner(reason: String) async -> Bool {
        await services.ownerCheck.confirm(reason: reason)
    }

    /// The users whose folders a session step uses or may use now: signed in, open, opening,
    /// closing, or leaving.
    private func keptDataInUse() -> Set<String> {
        var inUse = closing.userIDs.union(opens.keys)
        inUse.formUnion([store?.userID, opening, leaving?.userID, remembered.userID].compactMap(\.self))
        if case .signedIn(let userID, _) = phase { inUse.insert(userID) }
        return inUse
    }

    /// The users whose kept data a screen holds open or is opening, which no check or cleanup over
    /// every kept folder may change under it.
    private func keptDataOnScreen() -> Set<String> {
        Set(keptStores.keys).union(keptOpens.keys)
    }

    /// Asks the API whether each account this device kept a folder for was deleted, and marks
    /// those it deleted for the account-deleted screen, unbinding a device catalog bound to one.
    /// Call at launch and each time the signed-out screen shows. Does nothing offline, and a call
    /// while one runs waits for it. Never removes anything.
    public func checkKeptAccounts() async {
        if let running = keptAccountsCheck { return await running.value }
        guard hasNetwork, !updateRequired else { return }
        let inUse = keptDataInUse().union(keptDataOnScreen())
        let api = LiveAccountStatus(
            origin: apiOrigin, clientVersion: clientVersion, transport: services.transport,
            onUpdateRequired: { [weak self] in await self?.updateRequiredByServer() })
        let (tokens, root) = (services.savedTokens, storeRoot)
        let task = Task {
            let marked = await KeptAccounts.check(api: api, tokens: tokens, root: root, except: inUse)
            for userID in marked { await unbindDeviceCatalog(from: userID) }
        }
        keptAccountsCheck = task
        await task.value
        keptAccountsCheck = nil
    }

    /// Unbinds the device catalog from `userID`'s deleted account, through the session's store when
    /// the catalog is open there.
    private func unbindDeviceCatalog(from userID: String) async {
        if let store, store.isDevice {
            await Self.unbind(store, from: userID, diagnostics: diagnostics)
            return
        }
        holdDeviceCatalogForDeletion(of: userID)(true)
        await closing[CrosstuneStore.deviceStoreID]?.value
    }

    /// Syncs, then signs out, clears this device's copy of the user's catalog, and returns to the
    /// signed-out screens. A catalog that holds work the server lacks stays, hidden, for the same
    /// account's next sign-in. Refuses only while the device catalog's copy into the account has not
    /// settled.
    ///
    /// A second call for the same session, as from another window, ends as the first does. One for
    /// someone who signed in before the first call is done waits for it, then signs them out.
    public func signOut() async throws {
        let userID = try confirmedUserID()
        while let running = signingOut {
            if running.userID == userID, !running.hasEndedSession { return try await running.task.value }
            // Its failure goes to its own caller.
            _ = await running.task.result
            guard isStillSignedIn(userID) else { return }
            _ = try confirmedUserID()
        }
        // Before the task starts, so a sign-in reported first still takes the person over.
        let person = holdLeavingPerson(of: userID)
        let task = Task { try await signOut(userID, person: person) }
        signingOut = (userID, false, task)
        try await task.value
    }

    /// Call with `person`, that of `userID`, held.
    private func signOut(_ userID: String, person: LeavingPerson) async throws {
        defer {
            stopLeavingPerson(person)
            signingOut = nil
        }
        // Leaving locks the open store's writes before the clear checks it, so it waits for one still
        // opening.
        await opens[userID]?.task.value
        guard isStillSignedIn(userID) else { return }
        let (store, sync) = (store, sync)
        let task = Task {
            var requestFailure: (any Error)?
            var endsPerson = false
            try await Self.leave(
                userID: userID, store: store, root: storeRoot, savedTokens: services.savedTokens, sync: sync,
                analytics: analytics,
                diagnostics: diagnostics, settle: { await self.settleBeforeLeaving?() },
                refuseUnsettledCopy: { try await self.refuseUnsettledDeviceCopy(into: userID) },
                removeExports: services.removeExports,
                userLeft: { self.userLeft?($0, $1) },
                hasSignedInAgain: { self.phase == .signedIn(userID: userID, confirmed: true) },
                endsPerson: { endsPerson }, isAccountDeleted: { person.isAccountDeleted },
                deletedMark: { await self.marking[userID]?.value },
                endSession: {
                    // The request ends the session of whoever is signed in now.
                    if !self.isAnotherUserSignedIn(than: userID) {
                        // Clerk can sign out on this device even when its request fails. The folder
                        // then goes as after any sign-out.
                        let signedOutAnyway = { self.hasClerkLetGo(of: userID) }
                        do {
                            // The app opens on the signed-out screens, never the device catalog.
                            try await self.signOutOfClerk(startingWithoutAccount: false) { failure in
                                failure != nil && !signedOutAnyway()
                            }
                        } catch {
                            guard signedOutAnyway() else { throw error }
                            requestFailure = error
                        }
                        self.signOutOfPurchasesNow()
                    }
                    self.signingOut?.hasEndedSession = true
                    // Someone else's session may have started, and ended, during the request. Their
                    // sign-in ends the person, and `sessionEnded` would hide the end of their session.
                    if self.hasClerkLetGo(of: userID) { self.clerkUserChanged() }
                    self.sessionEnded(for: store)
                    // A deletion under way ends the person with its own event. If it fails,
                    // `stopLeavingPerson` ends them.
                    endsPerson = !person.isEnded && !self.isLeavingDeleted
                    if endsPerson { person.isEnded = true }
                }
            )
            if let requestFailure { throw requestFailure }
        }
        leaving = (userID, task)
        defer {
            leaving = nil
            // The view reports no change when the same user signed in before it saw the sign-out, and
            // may not have reported a sign-out that then failed. A store that did not open keeps its
            // failure on screen rather than opening again.
            if storeFailure == nil { phaseChanged() }
        }
        try await task.value
    }

    /// Lets go of the store being left, which leaving still locks and closes, so whoever signs in
    /// next gets one opened for them. Keeps what already belongs to them.
    private func sessionEnded(for left: CrosstuneStore?) {
        if store === left { closeStore() }
        needsSignIn = false
        if case .signedIn(_, confirmed: true) = phase { return }
        remembered.userID = nil
    }

    /// Deletes the account on the API, then this device's copy of it. Unsent changes are lost
    /// with the account. A failure throws ``LeaveError/deleteFailed`` when the API's answer
    /// proves nothing changed, and ``LeaveError/deleteUnconfirmed`` when no such answer came.
    /// An account linked to Apple first asks Apple to confirm, and throws
    /// ``LeaveError/appleNotConfirmed`` without sending anything when the musician cancels.
    public func deleteAccount() async throws {
        guard let userID = try? confirmedUserID() else { throw LeaveError.deleteFailed }
        try await Self.confirmThenDelete(
            hasApple: hasAppleSignIn,
            authorize: {
                isConfirmingWithApple = true
                defer { isConfirmingWithApple = false }
                return try await AppleAuthorization.code()
            },
            send: { body in try await delete(userID: userID, body: body) }
        )
    }

    func delete(userID: String, body: Operations.DeleteMeV1MeDelete.Input.Body?) async throws {
        // Apple's sheet can stay up for as long as the musician leaves it.
        guard isStillSignedIn(userID) else { throw LeaveError.deleteFailed }
        isLeavingDeleted = true
        let person = holdLeavingPerson(of: userID)
        let unbind = holdDeviceCatalogForDeletion(of: userID)
        defer {
            unbind(false)
            stopLeavingPerson(person)
            isLeavingDeleted = false
        }
        let transport = LostAnswerTransport(base: services.transport)
        let client = makeClient(for: userID, transport: transport)
        await opens[userID]?.task.value
        guard isStillSignedIn(userID) else { throw LeaveError.deleteFailed }
        // Read before any further wait, so they are never those of whoever signs in meanwhile.
        let (store, sync) = (store, sync)
        await settleBeforeLeaving?()
        do {
            try await Self.deleteAndLeave(
                userID: userID, store: store, root: storeRoot, savedTokens: services.savedTokens, sync: sync,
                analytics: analytics,
                deleteRemote: {
                    // Refused here rather than by the client, so the failure says that nothing changed.
                    guard isStillSignedIn(userID) else { throw LeaveError.deleteFailed }
                    try await Self.deleteRemote(wasAnswerLost: { transport.wasAnswerLost }) {
                        try await client.deleteMeV1MeDelete(body: body)
                    }
                    person.isAccountDeleted = true
                },
                removeExports: services.removeExports,
                userLeft: { self.userLeft?($0, $1) },
                isAnotherUserSignedIn: { self.isAnotherUserSignedIn(than: userID) },
                endSession: { try await endDeletedSession(of: person) }
            )
        } catch LeaveError.deleteUnconfirmed {
            throw LeaveError.deleteUnconfirmed
        } catch {
            throw LeaveError.deleteFailed
        }
        finishLeaving(deleted: userID, unbind: unbind, showsScreen: false)
    }

    /// Asks Apple for a code when the account has Sign in with Apple, then sends the delete
    /// with it. The code is single-use and short-lived, so it is asked for right before the
    /// request. A cancel sends nothing.
    static func confirmThenDelete(
        hasApple: Bool, authorize: () async throws -> String,
        send: (Operations.DeleteMeV1MeDelete.Input.Body?) async throws -> Void
    ) async throws {
        let code = try await appleCode(hasApple: hasApple, authorize: authorize)
        try await send(code.map { .json(.init(appleAuthorizationCode: $0)) })
    }

    /// The code Apple gives for a fresh authorization, which the API needs to revoke Sign in
    /// with Apple once the account is gone. Nil without asking when the account has no Apple
    /// sign-in. A cancel stops the delete. Any other failure deletes without a code, so a
    /// device where Apple's sheet cannot succeed can still delete the account, which App
    /// Review requires; Apple's authorization then stays in place.
    static func appleCode(hasApple: Bool, authorize: () async throws -> String) async throws -> String? {
        guard hasApple else { return nil }
        do {
            return try await authorize()
        } catch {
            logger.notice("\(appleFailureNote(error), privacy: .public)")
            if let failure = error as? ASAuthorizationError, failure.code == .canceled {
                throw LeaveError.appleNotConfirmed
            }
            return nil
        }
    }

    /// The log line for a failed Apple prompt. Carries only the error's domain and code, so
    /// nothing Apple put in the message reaches the log.
    nonisolated static func appleFailureNote(_ error: any Error) -> String {
        let failure = error as NSError
        return "Apple did not confirm the account delete: \(failure.domain) \(failure.code)"
    }

    /// Acts on a report that the account is gone in a task of its own: leaving waits out the sync run
    /// whose request is reporting this.
    private func startDeletionReport(of userID: String) {
        deletionReportTask = Task { await accountDeletedElsewhere(userID) }
    }

    /// The account was deleted elsewhere, such as on another device: this one signs out of it
    /// without a request of its own, and keeps its folder, marked, behind the account-deleted
    /// screen until the person chooses Delete there.
    ///
    /// - Parameter userID: The user whose request the API refused, who may no longer be the one the
    ///   app is open for.
    func accountDeletedElsewhere(_ userID: String) async {
        switch Self.deletionReport(of: userID, phase: phase, isLeavingDeleted: isLeavingDeleted) {
        case .ignore:
            return
        case .afterClerkLetGo:
            // A report for a user other than the one this launch signed out marks their folder but
            // shows no screen, which would name an account the person did not just leave.
            let wasSignedOutHere = identity.accountDeletedAfterClerkLetGo(of: userID) || signedOutUserID == userID
            await keepFolderAfterClerkLetGo(of: userID, showsScreen: wasSignedOutHere)
            return
        case .leave:
            break
        }
        isLeavingDeleted = true
        let person = holdLeavingPerson(of: userID)
        let unbind = holdDeviceCatalogForDeletion(of: userID)
        defer {
            unbind(false)
            stopLeavingPerson(person)
            isLeavingDeleted = false
        }
        // Started before any wait, so a sign-out or another user's sign-in meanwhile keeps the
        // folder, but not awaited here: a suspension now would let a sign-out end the person first.
        startMarkingDeleted(userID)
        await opens[userID]?.task.value
        guard isStillSignedIn(userID) else { return }
        person.isAccountDeleted = true
        let (store, sync) = (store, sync)
        await settleBeforeLeaving?()
        await Self.keepDeleted(
            userID: userID, store: store, root: storeRoot, sync: sync, analytics: analytics,
            removeExports: services.removeExports,
            userLeft: { self.userLeft?($0, $1) },
            isAnotherUserSignedIn: { self.isAnotherUserSignedIn(than: userID) },
            endSession: { try await endDeletedSession(of: person) })
        finishLeaving(deleted: userID, unbind: unbind, showsScreen: true)
    }

    /// Starts marking `userID`'s folder deleted off the main actor, registered as store work so a
    /// clear of that folder waits for the mark and then keeps the folder.
    @discardableResult
    private func startMarkingDeleted(_ userID: String) -> Task<Void, Never> {
        let root = storeRoot
        // A store still opening may not have its database yet, or may hold it busy, so the mark
        // tries again once the open is done. Never once a sign-out of the user has begun leaving:
        // that sign-out waits on this mark, and an open of the same user waits on that sign-out.
        let isSigningOut = leavingTask(for: userID) != nil
        let opening = opens[userID]?.task
        let task = Task {
            let first = await Self.markDeleted(userID, root: root)
            guard let opening, Self.marksAgainAfterOpen(first: first, isSigningOut: isSigningOut) else { return }
            await opening.value
            await Self.markDeleted(userID, root: root)
        }
        marking.register(task, for: userID)
        return task
    }

    /// Marks the folder a deleted account's ended session left, once any sign-out or close of it is
    /// done, and, when `showsScreen`, shows its screen while no one else is signed in. A folder
    /// already gone stays gone.
    private func keepFolderAfterClerkLetGo(of userID: String, showsScreen: Bool) async {
        _ = await leavingTask(for: userID)?.result
        for work in storeWork(for: userID) { await work.value }
        await startMarkingDeleted(userID).value
        do {
            guard try await Self.deletedMark(of: userID, root: storeRoot) != nil else { return }
        } catch {
            logger.error("A deleted account's folder mark could not be read: \(error, privacy: .private)")
            return
        }
        await unbindDeviceCatalog(from: userID)
        guard showsScreen, phase == .signedOut else { return }
        confirmedSignInThisLaunch = false
        accountDeletedScreenUserID = userID
    }

    /// The person ends with the account even when Clerk fails, unless another user's sign-in, which
    /// ends it, came first.
    private func endDeletedSession(of person: LeavingPerson) async throws {
        guard !isAnotherUserSignedIn(than: person.userID) else {
            defer { if !isAnotherUserSignedIn(than: person.userID) { person.isEnded = true } }
            try await services.account.signOut()
            return
        }
        defer { if !isAnotherUserSignedIn(than: person.userID) { person.isEnded = true } }
        // The app opens on the signed-out screens, not the device catalog. Someone who signed in
        // meanwhile keeps the choice for their own session. Both read the same answer, since
        // nothing waits between them.
        try await signOutOfClerk(startingWithoutAccount: false) { _ in
            isAnotherUserSignedIn(than: person.userID)
        }
    }

    /// Signs out of Clerk with the app set to open on the device catalog or not once the session
    /// ends. Set before Clerk lets go, so the app never passes through the other screen. Puts the
    /// earlier choice back when `restores`, called with Clerk's error or nil once it answered, says so.
    private func signOutOfClerk(
        startingWithoutAccount: Bool, restores: (_ failure: (any Error)?) -> Bool
    ) async throws {
        let earlier = startedWithoutAccount
        startedWithoutAccount = startingWithoutAccount
        do {
            try await services.account.signOut()
        } catch {
            if restores(error) { startedWithoutAccount = earlier }
            throw error
        }
        if restores(nil) { startedWithoutAccount = earlier }
    }

    /// What a report that the account is gone asks of the session.
    enum DeletionReport: Equatable {
        /// This device is already deleting or forgetting an account, or the report is for someone
        /// other than the open user.
        case ignore
        /// No user is open, so the report is for one Clerk already let go of, if any.
        case afterClerkLetGo
        /// Drop this device's copy of the open user's account.
        case leave
    }

    nonisolated static func deletionReport(of deletedUserID: String, phase: Phase, isLeavingDeleted: Bool)
        -> DeletionReport
    {
        guard !isLeavingDeleted else { return .ignore }
        guard case .signedIn(let userID, _) = phase else { return .afterClerkLetGo }
        return userID == deletedUserID ? .leave : .ignore
    }

    /// Signed out whether or not Clerk ended its session, since the account it belongs to is gone.
    /// Another user who signed in meanwhile keeps their store, and sees no screen for the deleted
    /// account. The signed-out page then reads as a return, since no account is left to sign back
    /// in to.
    ///
    /// `unbind` is the hold from ``holdDeviceCatalogForDeletion(of:)``, released here to unbind.
    /// `showsScreen` shows the account-deleted screen for a folder kept for the person to decide.
    private func finishLeaving(deleted userID: String, unbind: (Bool) -> Void, showsScreen: Bool) {
        unbind(true)
        // Its close waits for the unbind, which writes through the copy's open catalog.
        if deviceCopy?.accountUserID == userID { endDeviceCopy() }
        guard !isAnotherUserSignedIn(than: userID) else {
            if store?.userID == userID { closeStore() }
            return
        }
        // Someone else's session may have started and ended meanwhile. Forgetting them first would
        // hide that end, and their person would never be reset. While Clerk still holds the deleted
        // user, following it would identify them again.
        if services.account.user?.id != userID { clerkUserChanged() }
        forget()
        signedOutUserID = userID
        signOutOfPurchasesNow()
        confirmedSignInThisLaunch = false
        if showsScreen { accountDeletedScreenUserID = userID }
    }

    /// Only the status distinguishes a refusal here; the problem body has nothing the musician
    /// needs to see. A documented answer is the API's own, raised before anything committed. A
    /// thrown request, or an undocumented server error such as a gateway's or a 500 that may
    /// follow Clerk's delete, leaves the outcome unknown. So does any refusal once `wasAnswerLost` says
    /// that an earlier attempt of the same request got no such answer.
    static func deleteRemote(
        wasAnswerLost: () -> Bool = { false }, _ send: () async throws -> Operations.DeleteMeV1MeDelete.Output
    ) async throws {
        do {
            try await readDeleteAnswer(send)
        } catch {
            throw wasAnswerLost() ? LeaveError.deleteUnconfirmed : error
        }
    }

    private static func readDeleteAnswer(
        _ send: () async throws -> Operations.DeleteMeV1MeDelete.Output
    ) async throws {
        let response: Operations.DeleteMeV1MeDelete.Output
        do {
            response = try await send()
        } catch let error as ClientError where error.underlyingError is NotSignedIn {
            // Thrown in place of a first send, or of a resend after the API refused the first.
            throw LeaveError.deleteFailed
        } catch {
            throw LeaveError.deleteUnconfirmed
        }
        switch response {
        case .noContent: return
        case .unauthorized(let refused):
            // Another device deleted it first, which is the outcome this request asked for.
            if (try? refused.body.applicationProblemJson._type) == AuthMiddleware.accountDeletedProblem { return }
            throw APIStatusError(status: 401)
        case .unprocessableContent: throw APIStatusError(status: 422)
        case .tooManyRequests(let busy):
            throw APIStatusError(status: 429, retryAfterSeconds: LiveSyncAPI.seconds(busy.headers.retryAfter))
        case .badGateway: throw APIStatusError(status: 502)
        case .serviceUnavailable: throw APIStatusError(status: 503)
        case .undocumented(let status, _):
            if status >= 500 { throw LeaveError.deleteUnconfirmed }
            throw APIStatusError(status: status)
        }
    }

    /// Ends the session, then empties the shared URL cache, deletes export files no hand-off still
    /// reads, and clears the user's folder. The catalog is private data on a possibly shared device,
    /// so it goes with the session, unless it holds work the server lacks: then the whole folder
    /// stays, hidden, for the same account's next sign-in. It stays too when `endSession` throws. A
    /// sign-out's throws only when Clerk's request fails and either Clerk keeps the user or there is
    /// no store to lock.
    ///
    /// `settle` first finishes the writes the app holds back, so none lands after the store
    /// closes. It then syncs, so the folder holds as little only it has as it can. Unsent events,
    /// such as plays and scan views, go with a cleared folder: a little history is not worth keeping
    /// a folder for.
    ///
    /// Writes are locked once the session has ended, so the clear's check holds until the folder
    /// goes. A lock that fails keeps the folder, and is reported.
    ///
    /// `hasSignedInAgain` says whether the same user is back once the session has ended. Their
    /// folder then stays, and they have not left.
    ///
    /// `endsPerson` says, once the session has ended, whether the analytics person is still the
    /// leaving user's to end: someone else's sign-in or a deletion may have ended it, or will.
    ///
    /// `isAccountDeleted` says whether a deletion of the same account may have closed the store. A
    /// lock that fails then still keeps the folder, but is no failure to report.
    ///
    /// `deletedMark` waits for a deleted mark a deletion of the same account is writing, so the
    /// clear's check sees it and keeps the folder.
    ///
    /// `refuseUnsettledCopy` throws while a copy of the device catalog into the account still sends
    /// or uploads what it gave the account: clearing the account's catalog would send those rows a
    /// second time when the copy continues. It runs once, after sync stops, since it can report.
    static func leave(
        userID: String, store: CrosstuneStore?, root: URL, savedTokens: any SessionTokenStore,
        sync: (any LeavingSync)?, analytics: AnalyticsClient,
        diagnostics: DiagnosticsClient = .noop, settle: () async -> Void = {},
        refuseUnsettledCopy: () async throws -> Void = {},
        removeExports: () -> Void = ExportWorkFolder.removeLeftovers,
        userLeft: (String, ClearConsent) -> Void = { _, _ in }, hasSignedInAgain: () -> Bool = { false },
        endsPerson: () -> Bool = { true }, isAccountDeleted: () -> Bool = { false },
        deletedMark: () async -> Void = {}, endSession: () async throws -> Void
    ) async throws {
        await settle()
        if store != nil { await sync?.sync() }
        // Stopped, no trigger can start a sync against the folder being cleared.
        await sync?.stop()
        do {
            if store != nil { try await refuseUnsettledCopy() }
            try await endSession()
        } catch {
            sync?.resume()
            throw error
        }
        // Only an ended session forgets the person, so a refused sign-out keeps sending as them.
        // Before any wait, so it never forgets whoever signs in next.
        if endsPerson() {
            analytics.send(.signedOut)
            analytics.reset()
        }
        await sync?.cancelUploads()
        // Waits so the clear's check sees the mark, rather than deleting the folder before it lands.
        await deletedMark()
        let isLocked = await lockForClear(store, diagnostics: diagnostics, isAccountDeleted: isAccountDeleted())
        // The user cannot open their folder between this check and the clear: an open of them waits
        // for this sign-out to end.
        let isBack = hasSignedInAgain()
        try? store?.close()
        removeSessionCaches(removeExports: removeExports)
        guard !isBack else { return }
        // The session has ended, so the user has left even when the folder below fails to go.
        userLeft(userID, .keepWorkServerLacks)
        if isLocked { try await clearKeepingWorkServerLacks(userID: userID, root: root, savedTokens: savedTokens) }
    }

    /// Clears `userID`'s folder unless it holds work the server lacks, off the main actor, since
    /// its check can wait out another connection's lock. A cleared folder takes its saved session
    /// token with it, since the deleted check asks only about kept folders.
    @concurrent
    nonisolated static func clearKeepingWorkServerLacks(
        userID: String, root: URL, savedTokens: any SessionTokenStore
    ) async throws {
        if try CrosstuneStore.clear(userID: userID, root: root, consent: .keepWorkServerLacks) == .cleared {
            removeSavedToken(of: userID, from: savedTokens)
        }
    }

    /// Locks `store`'s writes, so a write still on its way cannot land between the clear's check
    /// and the folder going, and says whether the folder may be cleared. With no store, nothing can
    /// write. A lock that fails keeps the folder, and is reported unless a deletion of the account
    /// may have closed the store.
    private static func lockForClear(
        _ store: CrosstuneStore?, diagnostics: DiagnosticsClient, isAccountDeleted: Bool
    ) async -> Bool {
        guard let store else { return true }
        do {
            try await store.lockWrites()
            return true
        } catch {
            if !isAccountDeleted { diagnostics.report(FolderCheckFailure(error), area: .account) }
            return false
        }
    }

    /// Empties the shared URL cache and deletes export files no hand-off still reads, as every
    /// way out of an account's session does.
    private static func removeSessionCaches(removeExports: () -> Void) {
        URLCache.shared.removeAllCachedResponses()
        removeExports()
    }

    /// Deletes the account remotely, then this device's folder regardless of whether ending the
    /// session or the folder delete itself succeeds. The person confirmed the delete, so the folder
    /// goes with what only it holds. Once the account is gone on the API, the app must finish
    /// leaving; a folder this leaves behind goes at the next launch, since the clear records the
    /// person's confirmation before the folder moves.
    static func deleteAndLeave(
        userID: String, store: CrosstuneStore?, root: URL, savedTokens: any SessionTokenStore,
        sync: (any LeavingSync)?, analytics: AnalyticsClient,
        deleteRemote: () async throws -> Void, removeExports: () -> Void = ExportWorkFolder.removeLeftovers,
        userLeft: (String, ClearConsent) -> Void = { _, _ in }, isAnotherUserSignedIn: () -> Bool = { false },
        endSession: () async throws -> Void
    ) async throws {
        await sync?.stop()
        // Starts uploading the user's queued events before the request without waiting for it.
        // An event that lands after the API's first delete is caught by its delayed second pass.
        analytics.flush()
        do {
            try await deleteRemote()
        } catch {
            sync?.resume()
            throw error
        }
        await dropDeleted(
            store: store, sync: sync, analytics: analytics, removeExports: removeExports,
            isAnotherUserSignedIn: isAnotherUserSignedIn, endSession: endSession)
        do {
            try CrosstuneStore.clear(userID: userID, root: root, consent: .personConfirmed)
        } catch {
            logger.error("A deleted account's folder was not cleared: \(error, privacy: .private)")
        }
        removeSavedToken(of: userID, from: savedTokens)
        userLeft(userID, .personConfirmed)
    }

    /// Stops syncing, marks the folder of an account deleted elsewhere, then drops the session. The
    /// folder stays whole behind the account-deleted screen, since no one confirmed removing it
    /// here, and the mark keeps every clear the person did not confirm from removing it. It never
    /// throws: the account is already gone, so nothing here can leave it in place.
    static func keepDeleted(
        userID: String, store: CrosstuneStore?, root: URL, sync: (any LeavingSync)?, analytics: AnalyticsClient,
        removeExports: () -> Void = ExportWorkFolder.removeLeftovers,
        userLeft: (String, ClearConsent) -> Void = { _, _ in }, isAnotherUserSignedIn: () -> Bool = { false },
        endSession: () async throws -> Void
    ) async {
        await sync?.stop()
        // Again once sync has stopped, as a store still opening at the report had no database yet.
        await markDeleted(userID, root: root)
        await dropDeleted(
            store: store, sync: sync, analytics: analytics, removeExports: removeExports,
            isAnotherUserSignedIn: isAnotherUserSignedIn, endSession: endSession)
        userLeft(userID, .keepWorkServerLacks)
    }

    /// Marks `userID`'s folder for the account-deleted screen, through a connection of its own, so it
    /// works whether the store is open, closing, or closed. Off the main actor, since it can wait on
    /// the open store's writes. A failure is logged: the folder then still stays while it holds work
    /// the server lacked.
    ///
    /// - Returns: What the write did, nil when it failed.
    @concurrent
    @discardableResult
    private static func markDeleted(_ userID: String, root: URL) async -> CrosstuneStore.DeletedMarkWrite? {
        do {
            return try CrosstuneStore.markAccountDeleted(userID: userID, root: root)
        } catch {
            logger.error("A deleted account's folder was not marked: \(error, privacy: .private)")
            return nil
        }
    }

    /// Whether a mark should wait for the store's open and try again: whenever the first attempt
    /// did not write it, as with a store the open has yet to create or holds busy, unless a
    /// sign-out of the user had begun leaving as the mark started. That sign-out waits on the mark,
    /// and the open can wait on the sign-out.
    ///
    /// - Parameters:
    ///   - first: What the first attempt did, nil when the write failed.
    ///   - isSigningOut: Whether a sign-out of the user had begun leaving.
    static func marksAgainAfterOpen(first: CrosstuneStore.DeletedMarkWrite?, isSigningOut: Bool) -> Bool {
        !isSigningOut && first != .written
    }

    /// When `userID`'s folder was marked deleted, read off the main actor.
    @concurrent
    private static func deletedMark(of userID: String, root: URL) async throws -> Timestamp? {
        try CrosstuneStore.accountDeletedAt(userID: userID, root: root)
    }

    /// Clerk can let go of a deleted user by itself, so another may have signed in. Their session
    /// and their analytics person stay: their sign-in has already ended the deleted user's person.
    private static func dropDeleted(
        store: CrosstuneStore?, sync: (any LeavingSync)?, analytics: AnalyticsClient,
        removeExports: () -> Void, isAnotherUserSignedIn: () -> Bool, endSession: () async throws -> Void
    ) async {
        if !isAnotherUserSignedIn() { try? await endSession() }
        // Before any wait, so it never forgets whoever signs in next.
        if !isAnotherUserSignedIn() {
            // Reset first, so the event goes out unidentified rather than recreating the person.
            analytics.reset()
            analytics.send(.accountDeleted)
        }
        await sync?.cancelUploads()
        try? store?.close()
        removeSessionCaches(removeExports: removeExports)
    }

    private func confirmedUserID() throws -> String {
        guard !isOffline, case .signedIn(let userID, _) = phase else { throw LeaveError.offline }
        return userID
    }

    /// Whether `userID` is still the signed-in user after a wait, so leaving never acts on a
    /// store that belongs to whoever signed in meanwhile.
    private func isStillSignedIn(_ userID: String) -> Bool {
        guard case .signedIn(let current, _) = phase else { return false }
        return current == userID
    }

    /// Whether someone other than `userID` is signed in, so what the app holds for whoever is
    /// signed in is not dropped when `userID` leaves.
    public func isAnotherUserSignedIn(than userID: String) -> Bool {
        guard case .signedIn(let current, _) = phase else { return false }
        return current != userID
    }

    /// Holds the device catalog closed while `userID`'s account is being deleted, then unbinds it
    /// from that account when the deletion went through, so its tunes move into the next account
    /// the person signs in to. What the copy recorded goes with the account's store.
    ///
    /// Registered at once as the catalog's close work, before any wait of the deletion, so Start
    /// and another account's copy both open the catalog only after it. Call the returned function
    /// once with whether the account is gone; later calls do nothing.
    private func holdDeviceCatalogForDeletion(of userID: String) -> (_ isDeleted: Bool) -> Void {
        guard deviceCatalogExists else { return { _ in } }
        let deviceID = CrosstuneStore.deviceStoreID
        let earlier = storeWork(for: deviceID)
        // The copy into the deleted account, whose open catalog the unbind writes through rather
        // than opening a second connection to it.
        let copy = deviceCopy?.accountUserID == userID ? deviceCopy : nil
        let (decisions, decide) = AsyncStream.makeStream(of: Bool.self)
        let (root, diagnostics) = (storeRoot, diagnostics)
        let task = Task {
            for work in earlier { await work.value }
            var isDeleted = false
            for await decision in decisions {
                isDeleted = decision
                break
            }
            guard isDeleted else { return }
            if let copy {
                await copy.work?.value
                // The copy's close work closes it, after this.
                if let device = copy.device {
                    await Self.unbind(device, from: userID, diagnostics: diagnostics)
                    return
                }
            }
            // Finds no catalog when the copy finished meanwhile and deleted it.
            let device: CrosstuneStore
            do {
                guard try await Self.deviceCatalogBoundUser(root: root) == userID else { return }
                device = try await Self.openStore(
                    userID: CrosstuneStore.deviceStoreID, root: root, diagnostics: diagnostics
                ).get()
            } catch {
                // The catalog stays bound, and only a sign-in to the deleted account would continue it.
                diagnostics.report(error, area: .account)
                return
            }
            await Self.unbind(device, from: userID, diagnostics: diagnostics)
            try? device.close()
        }
        closing.register(task, for: deviceID)
        return { isDeleted in
            decide.yield(isDeleted)
            decide.finish()
        }
    }

    @concurrent
    private nonisolated static func unbind(
        _ device: CrosstuneStore, from userID: String, diagnostics: DiagnosticsClient
    ) async {
        do {
            try await DeviceCatalog.unbind(device, from: userID)
        } catch {
            // The catalog stays bound, and only a sign-in to the deleted account would continue it.
            diagnostics.report(error, area: .account)
        }
    }

    /// Starts the purchase client's sign-out before any suspension, so a Start right after it
    /// moves the client to the anonymous customer last.
    private func signOutOfPurchasesNow() {
        guard let signOutOfPurchases else { return }
        Task.immediate { await signOutOfPurchases() }
    }

    private func forget() {
        closeStore()
        remembered.userID = nil
        needsSignIn = false
    }

    /// The sign-out of `userID` under way, if any.
    private func leavingTask(for userID: String) -> Task<Void, any Error>? {
        leaving?.userID == userID ? leaving?.task : nil
    }

    /// Stops syncing at once, since the API client refuses every later request once Clerk holds
    /// another user's token or none, and closes the store once the run in flight has ended. A store its user is
    /// signing out of stays open until leaving has checked it for unsent work: a closed store
    /// cannot be checked, and an unchecked folder is never deleted.
    private func closeStore() {
        let (sync, store) = (self.sync, self.store)
        purchaseIdentity = nil
        sync?.shutDown()
        self.sync = nil
        self.store = nil
        storeFailure = nil
        guard let store else { return }
        let userID = store.userID
        let leaving = leavingTask(for: userID)
        let recovery = recovering[userID]
        closing.register(
            Task {
                // Its failure goes to the caller of `signOut()`.
                _ = await leaving?.result
                // Recovery writes to the store, so it ends before the store closes.
                await recovery?.value
                await sync?.finished()
                try? store.close()
            }, for: userID)
    }

    /// Opens the user's store off the main actor, first waiting out their previous one if it is
    /// still closing, an earlier open of it is still under way, or a sign-out may still delete its
    /// folder. Migrations and the folder scan can take a while on a large catalog, so the main actor
    /// never waits on them.
    private func openStore(for userID: String) {
        let previous = [closing[userID], opens[userID]?.task, folderClears[userID]].compactMap(\.self)
        let leaving = leavingTask(for: userID)
        let root = storeRoot
        let diagnostics = diagnostics
        opening = userID
        openCount += 1
        let number = openCount
        let task = Task { [weak self] in
            _ = await leaving?.result
            for earlier in previous { await earlier.value }
            guard self?.wantsStore(for: userID) == true else {
                self?.finishOpen(userID, number: number)
                return
            }
            if userID == CrosstuneStore.deviceStoreID {
                _ = await Self.deleteSettledDeviceCatalog(root: root, diagnostics: diagnostics)
            }
            let result = await Self.openStore(userID: userID, root: root, diagnostics: diagnostics)
            guard let self else {
                try? result.get().close()
                return
            }
            finishOpen(userID, number: number)
            guard wantsStore(for: userID) else {
                // Signed out or switched while it opened: nothing ever saw this store.
                try? result.get().close()
                return
            }
            closeStore()
            switch result {
            case .success(let opened): adopt(opened)
            case .failure(is CrosstuneStore.WrittenByNewerBuild):
                storeFailure = .updateRequired
            case .failure(let error):
                storeFailure = .couldNotOpen(
                    "Could not open this device's copy of your tunes: \(error.localizedDescription)")
            }
            stopWaitingForFirstPullIfBlocked()
        }
        opens[userID] = (number, task)
    }

    private func wantsStore(for userID: String) -> Bool {
        switch phase {
        case .signedIn(userID, _): store?.userID != userID
        case .device: userID == CrosstuneStore.deviceStoreID && store?.userID != userID
        default: false
        }
    }

    private func finishOpen(_ userID: String, number: Int) {
        if opens[userID]?.number == number { opens[userID] = nil }
        if opening == userID, opens[userID] == nil { opening = nil }
    }

    @concurrent
    private nonisolated static func openStore(
        userID: String, root: URL, diagnostics: DiagnosticsClient
    ) async -> Result<CrosstuneStore, any Error> {
        Result {
            try CrosstuneStore.open(userID: userID, root: root) { cut in
                diagnostics.warn(.cascadedRowsCut(table: cut.table.rawValue, rowID: cut.rowID, count: cut.count))
            }
        }
    }

    private func adopt(_ opened: CrosstuneStore) {
        if let last = lastOpenedUserID, last != CrosstuneStore.deviceStoreID, last != opened.userID {
            accountChangeCount += 1
        }
        lastOpenedUserID = opened.userID
        store = opened
        // Before anything for this store can buy, as the plan for it is made once it shows.
        identifyPurchasesIfDecided()
        sendDeviceReadsIfDecided()
        recovering.register(Task { [storeOpened] in await storeOpened(opened) }, for: opened.userID)
        // The device catalog belongs to no account, so nothing syncs it.
        guard opened.userID != CrosstuneStore.deviceStoreID else { return }
        let engine = SyncEngine(
            store: opened,
            api: services.syncAPI?(opened.userID)
                ?? LiveSyncAPI(
                    client: makeClient(for: opened.userID), tokenClient: .tokenConfirm(origin: apiOrigin),
                    storageOrigin: storageOrigin),
            uploads: uploads,
            isOffline: { [weak self] in self?.isOffline ?? true }, holdBackgroundTime: holdBackgroundTime,
            analytics: analytics, diagnostics: diagnostics)
        syncedUsageReported = false
        engine.onSynced = { [weak self] in self?.syncLanded(in: opened, storedUsage: $0) }
        sync = SessionSync(
            store: opened, engine: engine, uploads: uploads, isActive: isActive, isOffline: isOffline)
        identifyWithStorageUsage()
    }

    /// Only one user is signed in at a time, so any other folder was kept with work the server
    /// lacks, left by a sign-out that did not finish, or belongs to a store still closing or opening,
    /// which is cleared once that is done. A folder whose store is about to open, once its previous
    /// store has closed, is kept.
    private func deleteOtherFolders(keeping userID: String) {
        let pending =
            closing.tasks(except: userID) + opens.filter { $0.key != userID }.map(\.value.task)
            + marking.tasks(except: userID)
        guard !pending.isEmpty else { return deleteFoldersNotInUse(keeping: userID) }
        Task { [weak self] in
            for close in pending { await close.value }
            guard let self, case .signedIn(userID, confirmed: true) = phase else { return }
            deleteFoldersNotInUse(keeping: userID)
        }
    }

    private func deleteFoldersNotInUse(keeping userID: String) {
        Task { [weak self, storeRoot, uploads, savedTokens = services.savedTokens] in
            do {
                try await Self.deleteFolders(
                    root: storeRoot, uploads: uploads, savedTokens: savedTokens,
                    inUseNow: { [weak self] in self?.keptDataInUse() ?? [] },
                    clearStarted: { [weak self] in self?.folderClearStarted($0, $1) },
                    keep: { [weak self] in
                        guard let self, case .signedIn(userID, confirmed: true) = phase else { return nil }
                        return Self.foldersInUse(
                            signedIn: userID, open: store?.userID, opening: opening,
                            closing: closing.userIDs.union(opens.keys)
                        ).union(keptDataOnScreen())
                    })
            } catch {
                logger.error("Other users' folders were not deleted: \(error, privacy: .private)")
            }
        }
    }

    /// Cancel the upload tasks of every user not in `keep`, then clear their folders, so no transfer
    /// outlives its user's files or sends for a user who is not signed in. A folder that holds work
    /// the server lacks stays for its account's next sign-in, and one cleared takes its saved
    /// session token with it, unless `inUseNow` names its user by then: a token saved since is their
    /// new session's. `keep` lists the users whose folders are in use, nil once the cleanup no
    /// longer applies. It is read again after each wait, since a store may start opening
    /// meanwhile.
    static func deleteFolders(
        root: URL, uploads: any RecordingUploadTransport, savedTokens: any SessionTokenStore,
        inUseNow: @MainActor () -> Set<String>,
        clearStarted: @MainActor (_ userID: String, _ clear: Task<Void, Never>) -> Void = { _, _ in },
        keep: @MainActor () -> Set<String>?
    ) async throws {
        guard let before = keep() else { return }
        await uploads.cancelAll(exceptUserIDs: before)
        let cleared = try await CrosstuneStore.deleteOthers(
            root: root, inUse: { keep().map { $0.union(before) } }, clearStarted: clearStarted)
        // On the main actor with no wait, so no store of these users opens between check and removal.
        let inUse = inUseNow()
        for userID in cleared where !inUse.contains(userID) { removeSavedToken(of: userID, from: savedTokens) }
    }

    /// The users whose folders must survive a cleanup: the signed-in user, and any store that is
    /// open, about to open, or not yet closed.
    nonisolated static func foldersInUse(
        signedIn userID: String, open: String?, opening: String?, closing: Set<String>
    ) -> Set<String> {
        closing.union([userID, open, opening].compactMap(\.self))
    }

    private func connectivityChanged() {
        sync?.connectivityChanged(isOffline: isOffline)
        sendDeviceReadsIfDecided()
    }

    nonisolated static func isOffline(phase: Phase, hasNetwork: Bool, updateRequired: Bool) -> Bool {
        guard !updateRequired, hasNetwork else { return true }
        switch phase {
        // No account has no session to confirm, so only the connection decides.
        case .device: return false
        case .signedIn(_, confirmed: true): return false
        default: return true
        }
    }

    nonisolated static func phase(
        clerkLoaded: Bool,
        clerkUserID: String?,
        rememberedUserID: String?,
        graceElapsed: Bool,
        signedOutUserID: String? = nil,
        startedWithoutAccount: Bool = false
    ) -> Phase {
        let noAccount: Phase = startedWithoutAccount ? .device : .signedOut
        if clerkLoaded {
            guard let clerkUserID, clerkUserID != signedOutUserID else { return noAccount }
            return .signedIn(userID: clerkUserID, confirmed: true)
        }
        // No need to wait for Clerk: a user it loads later still wins over the device catalog.
        if startedWithoutAccount, rememberedUserID == nil { return .device }
        guard graceElapsed else { return .loading }
        return rememberedUserID.map { .signedIn(userID: $0, confirmed: false) } ?? noAccount
    }
}

/// What the sign-in from the device catalog, in `DeviceSignIn.swift`, needs of the session. The
/// session's stores, folders, and Clerk stay private to it.
extension AccountSession {
    /// Names the signed-in account to the purchase client, once, unless its store is not open yet
    /// or a device catalog may still go into it without the person's choice.
    func identifyPurchasesIfDecided() {
        guard let identifyPurchases, case .signedIn(let userID, let confirmed) = phase, store?.userID == userID,
            purchaseIdentity?.userID != userID, deviceSignIn?.isBeforeChoice != true
        else { return }
        // Before the sign-in is confirmed, the device catalog's binding is not read yet.
        if !confirmed, deviceCatalogExists { return }
        purchaseIdentity = (userID, Task.immediate { await identifyPurchases(userID) })
    }

    /// Adds the AI reads used on this device without an account to the signed-in account, unless the
    /// person can still cancel the sign-in. Sends nothing once the account has them, so each change
    /// that a failed send may have waited for calls it again.
    func sendDeviceReadsIfDecided() {
        guard case .signedIn(let userID, confirmed: true) = phase, store?.userID == userID, !isOffline,
            deviceSignIn?.isBeforeChoice != true
        else { return }
        let api = accountImport(for: userID)
        Task {
            do {
                try await api.sendDeviceReads()
            } catch {
                logger.error(
                    "The AI reads of this device were not sent: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Returns once the purchase client holds the signed-in account, so a restore lands on it.
    func purchasesIdentified() async {
        identifyPurchasesIfDecided()
        await purchaseIdentity?.task.value
    }

    /// Records the sweep's clear of `userID`'s folder until it ends, for opens of their store to
    /// wait for.
    func folderClearStarted(_ userID: String, _ clear: Task<Void, Never>) {
        folderClears.register(clear, for: userID)
    }

    /// The opens, recoveries, closes, deleted marks, and folder clears of `userID`'s store under
    /// way now, which a new open waits for.
    func storeWork(for userID: String) -> [Task<Void, Never>] {
        [closing[userID], opens[userID]?.task, recovering[userID], marking[userID], folderClears[userID]]
            .compactMap(\.self)
    }

    /// Opens the device catalog beside the open store. Wait out ``storeWork(for:)`` first.
    func openDeviceCatalog() async -> Result<CrosstuneStore, any Error> {
        await Self.openStore(userID: CrosstuneStore.deviceStoreID, root: storeRoot, diagnostics: diagnostics)
    }

    /// Closes the device catalog `copy` opened once its last step has ended, registered as the
    /// device catalog's close, so the device phase opens the catalog only once this let go of it.
    func closeDeviceCatalog(of copy: DeviceCopy) {
        let deviceID = CrosstuneStore.deviceStoreID
        let previous = closing[deviceID]
        let work = copy.work
        let task = Task {
            await previous?.value
            await work?.value
            try? copy.device?.close()
        }
        closing.register(task, for: deviceID)
    }

    /// The account the device catalog on disk is bound to, read off the main actor without opening
    /// it as a store.
    @concurrent
    nonisolated static func deviceCatalogBoundUser(root: URL) async throws -> String? {
        try DeviceCatalog.boundUser(root: root)
    }

    /// Where a copy left the device catalog on disk, read off the main actor without opening it as
    /// a store.
    @concurrent
    nonisolated static func deviceCatalogCopyState(root: URL) async throws -> DeviceCatalog.CopyState {
        try DeviceCatalog.copyState(root: root)
    }

    /// Deletes a device catalog whose copy settled but whose own delete failed, so it is never
    /// opened as the device's catalog or copied into an account again. Returns whether it deleted
    /// one. Call only while nothing holds the catalog open.
    @concurrent
    nonisolated static func deleteSettledDeviceCatalog(root: URL, diagnostics: DiagnosticsClient) async -> Bool {
        do {
            return try CrosstuneStore.clearSettledDeviceCatalog(root: root) == .cleared
        } catch {
            diagnostics.report(error, area: .account)
            return false
        }
    }

    /// Opens the account at the next launch rather than an empty device catalog.
    func forgetStartedWithoutAccount() {
        startedWithoutAccount = false
    }

    /// Moves what was shared for the device catalog into `userID`'s account, then drops what the
    /// app holds for the device catalog once nothing is left behind.
    func moveLeftoverSharedItems(into userID: String) async {
        sharedItemsMovedInto = userID
        if let moveDeviceSharedItems, await !moveDeviceSharedItems(userID) { return }
        userLeft?(CrosstuneStore.deviceStoreID, .keepWorkServerLacks)
    }

    /// Moves what a device catalog that is gone left behind, once per session of `userID`, so a
    /// move that failed is tried again without one on every change of phase.
    func moveLeftoverSharedItemsOnce(into userID: String) {
        guard moveDeviceSharedItems != nil, sharedItemsMovedInto != userID else { return }
        sharedItemsMovedInto = userID
        Task { await moveLeftoverSharedItems(into: userID) }
    }

    /// Syncs the open store now and returns once the run is done.
    func syncNow() async {
        await sync?.sync()
    }

    /// Ends `userID`'s session, clears the catalog it pulled on this device, and returns to the
    /// device catalog, for Cancel sign-in. Stops sync and locks writes as a sign-out does, so a
    /// catalog that holds work the server lacks, such as an edit made while the session ends, stays
    /// for the account's next sign-in rather than going.
    ///
    /// - Throws: Clerk's error when it could not end the session. Nothing changed then.
    func returnToDeviceCatalog(from userID: String) async throws {
        let account = store?.userID == userID ? store : nil
        let sync = account == nil ? nil : sync
        var isLocked = false
        // Registered as the sign-out under way, so the account's store stays open until the lock.
        let task = Task {
            // Stopped, no trigger can start a sync against the folder being cleared.
            await sync?.stop()
            do {
                try await endSessionForDeviceCatalog(of: userID)
            } catch {
                sync?.resume()
                throw error
            }
            await sync?.cancelUploads()
            // With no store to lock, one may still be opening, so the folder stays for the sweep at
            // the next confirmed sign-in.
            guard let account else { return }
            isLocked = await Self.lockForClear(account, diagnostics: diagnostics, isAccountDeleted: false)
        }
        leaving = (userID, task)
        let result = await task.result
        if leaving?.task == task { leaving = nil }
        try result.get()
        clerkUserChanged()
        phaseChanged()
        for work in storeWork(for: userID) { await work.value }
        // The same account signed in again meanwhile, and its catalog is open again.
        if case .signedIn(userID, _) = phase { return }
        Self.removeSessionCaches(removeExports: services.removeExports)
        if isLocked {
            let (root, diagnostics, savedTokens) = (storeRoot, diagnostics, services.savedTokens)
            // Registered as the folder's close, so a sign-in of the same user waits for the clear.
            let clearing = Task {
                do {
                    try await Self.clearKeepingWorkServerLacks(userID: userID, root: root, savedTokens: savedTokens)
                } catch {
                    // Swept by the next confirmed sign-in, as a folder a sign-out left behind is.
                    diagnostics.report(error, area: .account)
                }
            }
            closing.register(clearing, for: userID)
            await clearing.value
        }
        userLeft?(userID, .keepWorkServerLacks)
    }

    /// Signs out of Clerk with the app set to return to the device catalog.
    private func endSessionForDeviceCatalog(of userID: String) async throws {
        do {
            try await signOutOfClerk(startingWithoutAccount: true) { failure in
                failure != nil && !hasClerkLetGo(of: userID)
            }
        } catch {
            // Clerk can sign out on this device even when its request fails.
            guard hasClerkLetGo(of: userID) else { throw error }
        }
    }
}

/// Why sign-out could not check a user's folder for unsent work, as crash reporting gets it. Only
/// the error's domain and code: its description can hold SQL, a path with the user's ID, or a value
/// from a row.
struct FolderCheckFailure: Error, Equatable {
    let domain: String
    let code: Int
}

extension FolderCheckFailure {
    init(_ error: any Error) {
        let failure = error as NSError
        self.init(domain: failure.domain, code: failure.code)
    }
}

/// The last signed-in Clerk user ID, kept so the app can open offline. It identifies the
/// user and grants nothing: the session itself stays in Clerk's storage.
public final class RememberedUser: @unchecked Sendable {
    private static let key = "lastSignedInUserID"
    private static let deletedKey = "deletedUserID"
    private static let startedWithoutAccountKey = "startedWithoutAccount"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var userID: String? {
        get { defaults.string(forKey: Self.key) }
        set { defaults.set(newValue, forKey: Self.key) }
    }

    /// A deleted account's user, kept signed out until Clerk lets go of them.
    public var deletedUserID: String? {
        get { defaults.string(forKey: Self.deletedKey) }
        set { defaults.set(newValue, forKey: Self.deletedKey) }
    }

    /// Whether the person chose to use the app without an account, so launch opens the device
    /// catalog.
    public var startedWithoutAccount: Bool {
        get { defaults.bool(forKey: Self.startedWithoutAccountKey) }
        set { defaults.set(newValue, forKey: Self.startedWithoutAccountKey) }
    }
}
