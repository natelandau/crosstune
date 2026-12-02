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
    }

    /// Why the app cannot sign out or delete the account right now.
    public enum LeaveError: LocalizedError, Equatable {
        /// Clerk cannot reach its servers, so it cannot end the session.
        case offline
        /// The outbox holds changes the API has not received.
        case unsyncedChanges
        /// A recording's audio exists only on this device.
        case unuploadedRecordings
        /// A scan's image exists only on this device.
        case unuploadedScans
        /// Deleting the account failed before the API confirmed it, so nothing changed.
        case deleteFailed
        /// No answer from the API says whether the delete went through.
        case deleteUnconfirmed
        /// Apple did not confirm the account, so the delete was never sent.
        case appleNotConfirmed

        public static let offlineMessage = "This needs a connection."
        public static let unsyncedChangesMessage = "Some changes have not synced yet. Try again once they have."
        public static let unuploadedRecordingsMessage =
            "Some recordings have not uploaded yet. Delete them in Recordings, or wait until they upload."
        public static let unuploadedScansMessage =
            "Some scans have not uploaded yet. Delete them from their tune, or wait until they upload."
        public static let deleteFailedMessage = "Your account was not deleted. Nothing was changed. Try again."
        public static let deleteUnconfirmedMessage =
            "The delete could not be confirmed, so your account may already be deleted. Check your connection and try again."
        public static let appleNotConfirmedMessage = "Your account was not deleted. Confirm with Apple to delete it."

        public var errorDescription: String? {
            switch self {
            case .offline: Self.offlineMessage
            case .unsyncedChanges: Self.unsyncedChangesMessage
            case .unuploadedRecordings: Self.unuploadedRecordingsMessage
            case .unuploadedScans: Self.unuploadedScansMessage
            case .deleteFailed: Self.deleteFailedMessage
            case .deleteUnconfirmed: Self.deleteUnconfirmedMessage
            case .appleNotConfirmed: Self.appleNotConfirmedMessage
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

    /// The signed-in user's catalog. Nil while no one is signed in, or when it failed to open.
    public private(set) var store: CrosstuneStore?
    /// Why the store did not open.
    public private(set) var storeFailure: String?

    /// True once the account is deleted, from this device or another, until the next sign-in.
    public private(set) var showsDeletedNotice = false

    /// A deleted account's user, signed out on this device even while Clerk still holds a
    /// session for it, so a failed sign-out never reopens a store for an account that is gone.
    /// Kept across launches, since Clerk can restore that user from its cache, and a user
    /// identified again would bring back the analytics person the API deletes.
    private var signedOutUserID: String? {
        didSet { remembered.deletedUserID = signedOutUserID }
    }

    /// Keeps the open store in step with the API. Nil while no store is open.
    public var syncEngine: SyncEngine? { sync?.engine }

    /// The API client every request goes through. A request the API refuses even with a fresh
    /// token sets ``needsSignIn``.
    @ObservationIgnored public private(set) lazy var client: CrosstuneAPI.Client = Self.makeClient(
        origin: apiOrigin,
        tokens: ClerkTokens(),
        clientVersion: clientVersion,
        analytics: analytics,
        diagnostics: diagnostics,
        onUnauthorized: { [weak self] in await self?.sessionRejected() },
        // Not awaited: leaving waits out the sync run whose request is reporting this.
        onAccountDeleted: { [weak self] in
            Task { @MainActor in await self?.accountDeletedElsewhere() }
        },
        // Awaited, so the run that met the refusal already reads offline when it fails.
        onUpdateRequired: { [weak self] in await self?.updateRequiredByServer() }
    )

    /// The API client ``client`` holds, which reports a created account to `analytics` and
    /// notes each server error for `diagnostics`.
    /// `transport` replaces URLSession in tests.
    static func makeClient(
        origin: URL,
        tokens: any TokenProvider,
        clientVersion: String,
        analytics: AnalyticsClient,
        diagnostics: DiagnosticsClient = .noop,
        transport: any ClientTransport = URLSessionTransport.crosstune,
        onUnauthorized: @escaping @Sendable () async -> Void,
        onAccountDeleted: @escaping @Sendable () async -> Void,
        onUpdateRequired: @escaping @Sendable () async -> Void
    ) -> CrosstuneAPI.Client {
        .crosstune(
            origin: origin, tokens: tokens, clientVersion: clientVersion, onUnauthorized: onUnauthorized,
            onAccountDeleted: onAccountDeleted, onAccountCreated: { analytics.send(.accountCreated(trial: $0)) },
            onUpdateRequired: onUpdateRequired,
            onServerError: { diagnostics.serverError(status: $0, traceID: $1) }, transport: transport)
    }

    private let remembered: RememberedUser
    private let storeRoot: URL
    private let apiOrigin: URL
    private let clientVersion: String
    private let storageOrigin: URL?
    private var graceElapsed = false
    private var sync: SessionSync?
    @ObservationIgnored private var isActive: Bool?
    /// Stores still closing, by user ID, so a folder never has two open at once.
    @ObservationIgnored private var closing: [String: Task<Void, Never>] = [:]
    /// The user whose store is opening, once their previous one has closed.
    @ObservationIgnored private var opening: String?
    /// Opens still under way, by user ID, so a folder is never deleted or opened twice while
    /// one runs. Each carries a number so only the latest open for a user clears its entry.
    @ObservationIgnored private var opens: [String: (number: Int, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private var openCount = 0
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    /// True while this device is deleting the account or forgetting a deleted one.
    @ObservationIgnored private var isLeavingDeleted = false
    /// Set through sign-out, so a change of Clerk's user meanwhile leaves the analytics reset to
    /// leaving, which sends `signed_out` first.
    @ObservationIgnored private var isSigningOut = false
    /// Whether a sync of the open store has identified the person with the API's usage.
    @ObservationIgnored private var syncedUsageReported = false
    @ObservationIgnored private let analytics: AnalyticsClient
    @ObservationIgnored private let diagnostics: DiagnosticsClient
    @ObservationIgnored private var identity: AnalyticsIdentity
    @ObservationIgnored private let storeOpened: @MainActor (CrosstuneStore) async -> Void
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
    ///   - storeOpened: Work to start each time a user's store opens. It runs in the background, and
    ///     nothing waits for it.
    public init(
        publishableKey: String, apiOrigin: URL, clientVersion: String, storageOrigin: URL? = nil,
        remembered: RememberedUser = RememberedUser(), storeRoot: URL = CrosstuneStore.defaultRoot,
        analytics: AnalyticsClient = .noop, diagnostics: DiagnosticsClient = .noop,
        deviceSettings: @escaping @MainActor () -> [SettingChange] = { [] },
        assistiveTech: @escaping @MainActor () -> [AssistiveTechnology]? = { nil },
        uploads: any RecordingUploadTransport = BackgroundUploadSession.shared,
        holdBackgroundTime: @escaping BackgroundTimeHolder,
        storeOpened: @escaping @MainActor (CrosstuneStore) async -> Void = { _ in }
    ) {
        self.analytics = analytics
        self.storeOpened = storeOpened
        self.uploads = uploads
        self.holdBackgroundTime = holdBackgroundTime
        self.diagnostics = diagnostics
        identity = AnalyticsIdentity(analytics: analytics, deviceSettings: deviceSettings, assistiveTech: assistiveTech)
        self.remembered = remembered
        signedOutUserID = remembered.deletedUserID
        self.storeRoot = storeRoot
        self.apiOrigin = apiOrigin
        self.clientVersion = clientVersion
        self.storageOrigin = storageOrigin
        Clerk.configure(publishableKey: publishableKey)
        // A signed-out launch never sweeps other users' folders, so a sign-out's deletion that a
        // quit interrupted is finished here.
        CrosstuneStore.removeTrash(root: storeRoot)
        Task { [weak self] in
            try? await Task.sleep(for: Self.loadGrace)
            self?.graceElapsed = true
        }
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
        let clerk = Clerk.shared
        return Self.phase(
            clerkLoaded: clerk.isLoaded,
            clerkUserID: clerk.user?.id,
            rememberedUserID: remembered.userID,
            graceElapsed: graceElapsed,
            signedOutUserID: signedOutUserID
        )
    }

    /// The signed-in Clerk user, for views that watch it change.
    public var clerkUserID: String? { Clerk.shared.user?.id }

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
        let clerk = Clerk.shared
        guard clerk.isLoaded else { return }
        let userID = Self.follow(
            clerkUserID: clerk.user?.id, signedUpAt: clerk.user?.createdAt, isLeaving: isSigningOut || isLeavingDeleted,
            signedOutUserID: &signedOutUserID, remembered: remembered, identity: &identity)
        identifyWithStorageUsage()
        if userID == nil {
            needsSignIn = false
        } else {
            showsDeletedNotice = false
        }
    }

    /// Follows Clerk's user: drops the deleted-user mask once Clerk lets go of that user, keeps
    /// a masked user signed out and unidentified, reports the change to analytics, and remembers
    /// the result.
    ///
    /// - Returns: The user the app is open for, nil for none or a masked one.
    static func follow(
        clerkUserID: String?, signedUpAt: Date?, isLeaving: Bool, signedOutUserID: inout String?,
        remembered: RememberedUser, identity: inout AnalyticsIdentity
    ) -> String? {
        // Once Clerk has let go of the deleted user too, the local sign-out has nothing to cover.
        if clerkUserID != signedOutUserID { signedOutUserID = nil }
        let userID = clerkUserID == signedOutUserID ? nil : clerkUserID
        identity.userChanged(to: userID, from: remembered.userID, isLeaving: isLeaving, signedUpAt: signedUpAt)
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
        guard !isSigningOut, !isLeavingDeleted, case .signedIn(userID, confirmed: true) = phase else { return false }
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
        guard Self.identifiesAfterSync(storedUsage: storedUsage, reported: syncedUsageReported),
            store === synced
        else { return }
        identifyWithStorageUsage { [weak self] carried in
            guard carried, let self, store === synced else { return }
            syncedUsageReported = true
        }
    }

    /// Called by the API client when the API refuses the session twice.
    public func sessionRejected() {
        needsSignIn = true
    }

    /// Called by the API client when the API refuses this build. Asks for the update once and
    /// takes the app offline, so the run that met the refusal and every later one end without
    /// another request.
    func updateRequiredByServer() {
        if updatePrompt.refused(at: Date()) { connectivityChanged() }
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
        switch phase {
        case .loading:
            break
        case .signedOut:
            closeStore()
        case .signedIn(let userID, let confirmed):
            if store?.userID != userID, opening != userID {
                closeStore()
                openStore(for: userID)
            }
            if confirmed { deleteOtherFolders(keeping: userID) }
        }
        connectivityChanged()
    }

    /// Finishes the writes the app still holds back, such as a speed change settling, before
    /// leaving checks what is unsynced and closes the store. Set by the app.
    public var settleBeforeLeaving: (@MainActor () async -> Void)?

    /// Called with the user's ID once they signed out or their account was deleted, so the app
    /// drops what else it holds for them. Never called when only the session ended. Set by the app.
    public var userLeft: (@MainActor (_ userID: String) -> Void)?

    /// Syncs, then signs out and deletes this device's copy of the user's catalog. Refuses while
    /// any change or recording is still only on this device, since it would go with the catalog.
    public func signOut() async throws {
        let userID = try confirmedUserID()
        isSigningOut = true
        defer { isSigningOut = false }
        // Leaving checks the open store for unsent work, so it waits for one still opening.
        await opens[userID]?.task.value
        guard isStillSignedIn(userID) else { return }
        try await Self.leave(
            userID: userID, store: store, root: storeRoot, sync: sync, analytics: analytics,
            settle: { await self.settleBeforeLeaving?() },
            userLeft: { self.userLeft?($0) },
            endSession: { try await Clerk.shared.auth.signOut() }
        )
        forget()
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

    private func delete(userID: String, body: Operations.DeleteMeV1MeDelete.Input.Body?) async throws {
        // Apple's sheet can stay up for as long as the musician leaves it.
        guard isStillSignedIn(userID) else { throw LeaveError.deleteFailed }
        isLeavingDeleted = true
        defer { isLeavingDeleted = false }
        let client = client
        await opens[userID]?.task.value
        guard isStillSignedIn(userID) else { throw LeaveError.deleteFailed }
        await settleBeforeLeaving?()
        do {
            try await Self.deleteAndLeave(
                userID: userID, store: store, root: storeRoot, sync: sync, analytics: analytics,
                deleteRemote: { try await Self.deleteRemote { try await client.deleteMeV1MeDelete(body: body) } },
                userLeft: { self.userLeft?($0) },
                endSession: { try await Clerk.shared.auth.signOut() }
            )
        } catch LeaveError.deleteUnconfirmed {
            throw LeaveError.deleteUnconfirmed
        } catch {
            throw LeaveError.deleteFailed
        }
        finishLeaving(deleted: userID)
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

    /// Another device deleted the account: this one drops its copy as if it had made the
    /// delete, without a request of its own.
    func accountDeletedElsewhere() async {
        let userID: String
        switch Self.deletionReport(phase: phase, isLeavingDeleted: isLeavingDeleted) {
        case .ignore:
            return
        case .afterClerkLetGo:
            if identity.accountDeletedAfterClerkLetGo() { showsDeletedNotice = true }
            return
        case .leave(let leaving):
            userID = leaving
        }
        isLeavingDeleted = true
        defer { isLeavingDeleted = false }
        await opens[userID]?.task.value
        guard isStillSignedIn(userID) else { return }
        await settleBeforeLeaving?()
        await Self.forgetDeleted(
            userID: userID, store: store, root: storeRoot, sync: sync, analytics: analytics,
            userLeft: { self.userLeft?($0) },
            endSession: { try await Clerk.shared.auth.signOut() })
        finishLeaving(deleted: userID)
    }

    /// What a report that the account is gone asks of the session.
    enum DeletionReport: Equatable {
        /// This device is already deleting or forgetting the account.
        case ignore
        /// No user is open, so the report is for one Clerk already let go of, if any.
        case afterClerkLetGo
        /// Drop this device's copy of the open user's account.
        case leave(userID: String)
    }

    nonisolated static func deletionReport(phase: Phase, isLeavingDeleted: Bool) -> DeletionReport {
        guard !isLeavingDeleted else { return .ignore }
        guard case .signedIn(let userID, _) = phase else { return .afterClerkLetGo }
        return .leave(userID: userID)
    }

    /// Signed out whether or not Clerk ended its session, since the account it belongs to is gone.
    private func finishLeaving(deleted userID: String) {
        forget()
        signedOutUserID = userID
        showsDeletedNotice = true
    }

    /// Only the status distinguishes a refusal here; the problem body has nothing the musician
    /// needs to see. A documented answer is the API's own, raised before anything committed. A
    /// thrown request, or an undocumented server error such as a gateway's or a 500 that may
    /// follow Clerk's delete, leaves the outcome unknown.
    static func deleteRemote(_ send: () async throws -> Operations.DeleteMeV1MeDelete.Output) async throws {
        let response: Operations.DeleteMeV1MeDelete.Output
        do {
            response = try await send()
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

    /// Ends the session, then empties the shared URL cache, deletes export files no hand-off
    /// still reads, and deletes the user's folder. The catalog is private data on a possibly
    /// shared device, so it goes with the session; if ending the session fails, it stays.
    ///
    /// `settle` first finishes the writes the app holds back, so none lands after the store
    /// closes. It then syncs and refuses while any edit is still only on this device, since the
    /// folder takes it along. Unsent events, such as plays and scan views, go with it: a little
    /// history is not worth blocking sign-out.
    ///
    /// The store stays writable while sync stops and the session ends, so the check runs again
    /// after each. An edit that lands while the session ends keeps the folder, signed out, for
    /// the same account to sync on its next sign-in.
    static func leave(
        userID: String, store: CrosstuneStore?, root: URL, sync: (any LeavingSync)?, analytics: AnalyticsClient,
        settle: () async -> Void = {}, removeExports: () -> Void = ExportWorkFolder.removeLeftovers,
        userLeft: (String) -> Void = { _ in }, endSession: () async throws -> Void
    ) async throws {
        await settle()
        if let store {
            await sync?.sync()
            try await refuseUnsent(in: store)
        }
        // Stopped, no trigger can start a sync against the folder being deleted.
        await sync?.stop()
        do {
            if let store { try await refuseUnsent(in: store) }
            try await endSession()
        } catch {
            sync?.resume()
            throw error
        }
        await sync?.cancelUploads()
        // Only an ended session forgets the person, so a refused sign-out keeps sending as them.
        analytics.send(.signedOut)
        analytics.reset()
        // With writes locked, the store refuses any write still on its way, so the check holds
        // until the folder goes.
        var keepsFolder = false
        if let store { keepsFolder = (try? await store.lockWritesUnlessUnsent()) != true }
        try? store?.close()
        URLCache.shared.removeAllCachedResponses()
        removeExports()
        // The session has ended, so the user has left even when the folder below fails to go.
        userLeft(userID)
        if !keepsFolder { try CrosstuneStore.delete(userID: userID, root: root) }
    }

    /// Throws the ``LeaveError`` for the first kind of work still only on this device.
    private static func refuseUnsent(in store: CrosstuneStore) async throws {
        if try await store.pendingEditCount() > 0 { throw LeaveError.unsyncedChanges }
        if try await store.notUploadedRecordingCount() > 0 { throw LeaveError.unuploadedRecordings }
        if try await store.notUploadedScanCount() > 0 { throw LeaveError.unuploadedScans }
    }

    /// Deletes the account remotely, then this device's folder regardless of whether ending the
    /// session or the folder delete itself succeeds. Once the account is gone on the API, the
    /// app must finish leaving; a folder this leaves behind is swept on the next sign-in by
    /// ``deleteOtherFolders(keeping:)``.
    static func deleteAndLeave(
        userID: String, store: CrosstuneStore?, root: URL, sync: (any LeavingSync)?, analytics: AnalyticsClient,
        deleteRemote: () async throws -> Void, removeExports: () -> Void = ExportWorkFolder.removeLeftovers,
        userLeft: (String) -> Void = { _ in }, endSession: () async throws -> Void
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
            userID: userID, store: store, root: root, sync: sync, analytics: analytics, removeExports: removeExports,
            userLeft: userLeft, endSession: endSession)
    }

    /// Stops syncing, then drops this device's copy of an account another device deleted. It
    /// never throws: the account is already gone, so nothing here can leave it in place.
    static func forgetDeleted(
        userID: String, store: CrosstuneStore?, root: URL, sync: (any LeavingSync)?, analytics: AnalyticsClient,
        removeExports: () -> Void = ExportWorkFolder.removeLeftovers, userLeft: (String) -> Void = { _ in },
        endSession: () async throws -> Void
    ) async {
        await sync?.stop()
        await dropDeleted(
            userID: userID, store: store, root: root, sync: sync, analytics: analytics, removeExports: removeExports,
            userLeft: userLeft, endSession: endSession)
    }

    private static func dropDeleted(
        userID: String, store: CrosstuneStore?, root: URL, sync: (any LeavingSync)?, analytics: AnalyticsClient,
        removeExports: () -> Void, userLeft: (String) -> Void, endSession: () async throws -> Void
    ) async {
        try? await endSession()
        await sync?.cancelUploads()
        // Reset first, so the event goes out unidentified rather than recreating the person.
        analytics.reset()
        analytics.send(.accountDeleted)
        try? store?.close()
        URLCache.shared.removeAllCachedResponses()
        removeExports()
        try? CrosstuneStore.delete(userID: userID, root: root)
        userLeft(userID)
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

    private func forget() {
        closeStore()
        remembered.userID = nil
        needsSignIn = false
    }

    /// Stops syncing at once, since the next request would carry whichever user's token Clerk
    /// holds by then, and closes the store once the run in flight has ended.
    private func closeStore() {
        let (sync, store) = (self.sync, self.store)
        sync?.shutDown()
        self.sync = nil
        self.store = nil
        storeFailure = nil
        guard let store else { return }
        let userID = store.userID
        closing[userID] = Task { [weak self] in
            await sync?.finished()
            try? store.close()
            self?.closing[userID] = nil
        }
    }

    /// Opens the user's store off the main actor, first waiting out their previous one if it is
    /// still closing or an earlier open of it is still under way. Migrations and the folder scan
    /// can take a while on a large catalog, so the main actor never waits on them.
    private func openStore(for userID: String) {
        let previous = [closing[userID], opens[userID]?.task].compactMap(\.self)
        let root = storeRoot
        let diagnostics = diagnostics
        opening = userID
        openCount += 1
        let number = openCount
        let task = Task { [weak self] in
            for earlier in previous { await earlier.value }
            guard self?.wantsStore(for: userID) == true else {
                self?.finishOpen(userID, number: number)
                return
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
            case .failure(let error):
                storeFailure = "Could not open this device's copy of your tunes: \(error.localizedDescription)"
            }
        }
        opens[userID] = (number, task)
    }

    private func wantsStore(for userID: String) -> Bool {
        guard case .signedIn(userID, _) = phase else { return false }
        return store?.userID != userID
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
        store = opened
        let engine = SyncEngine(
            store: opened,
            api: LiveSyncAPI(
                client: client, tokenClient: .tokenConfirm(origin: apiOrigin), storageOrigin: storageOrigin),
            uploads: uploads,
            isOffline: { [weak self] in self?.isOffline ?? true }, holdBackgroundTime: holdBackgroundTime,
            analytics: analytics, diagnostics: diagnostics)
        syncedUsageReported = false
        engine.onSynced = { [weak self] in self?.syncLanded(in: opened, storedUsage: $0) }
        sync = SessionSync(
            store: opened, engine: engine, uploads: uploads, isActive: isActive, isOffline: isOffline)
        Task { [storeOpened] in await storeOpened(opened) }
        identifyWithStorageUsage()
    }

    /// Only one user is signed in at a time, so any other folder was left by a sign-out that did
    /// not finish, or belongs to a store still closing or opening, which is deleted once that is
    /// done. A folder whose store is about to open, once its previous store has closed, is kept.
    private func deleteOtherFolders(keeping userID: String) {
        let pending =
            closing.filter { $0.key != userID }.map(\.value) + opens.filter { $0.key != userID }.map(\.value.task)
        guard !pending.isEmpty else { return deleteFoldersNotInUse(keeping: userID) }
        Task { [weak self] in
            for close in pending { await close.value }
            guard let self, case .signedIn(userID, confirmed: true) = phase else { return }
            deleteFoldersNotInUse(keeping: userID)
        }
    }

    private func deleteFoldersNotInUse(keeping userID: String) {
        Task { [weak self, storeRoot, uploads] in
            do {
                try await Self.deleteFolders(root: storeRoot, uploads: uploads) { [weak self] in
                    guard let self, case .signedIn(userID, confirmed: true) = phase else { return nil }
                    return Self.foldersInUse(
                        signedIn: userID, open: store?.userID, opening: opening,
                        closing: Set(closing.keys).union(opens.keys))
                }
            } catch {
                logger.error("Other users' folders were not deleted: \(error, privacy: .private)")
            }
        }
    }

    /// Cancel the upload tasks of every user whose folder goes, then delete those folders, so no
    /// transfer outlives its user's files. `keep` lists the users whose folders stay, nil once
    /// the cleanup no longer applies. It is read again after the cancel, since a store may start
    /// opening meanwhile.
    static func deleteFolders(
        root: URL, uploads: any RecordingUploadTransport, keep: @MainActor () -> Set<String>?
    ) async throws {
        guard let before = keep() else { return }
        await uploads.cancelAll(exceptUserIDs: before)
        guard let after = keep() else { return }
        try CrosstuneStore.deleteOthers(keeping: before.union(after), root: root)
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
    }

    nonisolated static func isOffline(phase: Phase, hasNetwork: Bool, updateRequired: Bool) -> Bool {
        guard !updateRequired, hasNetwork, case .signedIn(_, confirmed: true) = phase else { return true }
        return false
    }

    nonisolated static func phase(
        clerkLoaded: Bool,
        clerkUserID: String?,
        rememberedUserID: String?,
        graceElapsed: Bool,
        signedOutUserID: String? = nil
    ) -> Phase {
        if clerkLoaded {
            guard let clerkUserID, clerkUserID != signedOutUserID else { return .signedOut }
            return .signedIn(userID: clerkUserID, confirmed: true)
        }
        guard graceElapsed else { return .loading }
        return rememberedUserID.map { .signedIn(userID: $0, confirmed: false) } ?? .signedOut
    }
}

/// The last signed-in Clerk user ID, kept so the app can open offline. It identifies the
/// user and grants nothing: the session itself stays in Clerk's storage.
public final class RememberedUser: @unchecked Sendable {
    private static let key = "lastSignedInUserID"
    private static let deletedKey = "deletedUserID"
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
}
