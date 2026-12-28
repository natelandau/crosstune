import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneCommands
import CrosstuneStore
import CrosstuneSync
import CrosstuneVocabulary
import Foundation
import GRDB
import Observation

/// What the settings screen reads from the store in one go.
struct StoredSettings: Equatable, Sendable {
    /// Every instrument the settings row holds, known to this build or not.
    var instruments: Set<String>
    /// Every service the settings row searches, known to this build or not.
    var searchProviders: Set<String>
    var audioQuality: String
    var playFirst: String
    var newTuneGenre: String?
    var newTuneStatus: String
    var tunerA4Hz: Int
    var keepsOffline: Bool
    /// Whether the account allows photos or texts to be sent to be read with AI.
    var readsListsWithAI: Bool
    var invalidChanges: Int
    var storage: StorageUsage?
    /// The audio this device holds, captured or downloaded.
    var localAudioBytes: Int64

    static func fetch(_ db: Database, settingsRow: String) throws -> StoredSettings {
        let row = try liveRow(db, settingsRow: settingsRow)
        return StoredSettings(
            instruments: Set(row?.instruments ?? []),
            searchProviders: Set(row?.searchProviders ?? searchableProviders),
            audioQuality: quality(row),
            playFirst: storedPlayFirst(row),
            newTuneGenre: storedNewTuneGenre(row),
            newTuneStatus: storedNewTuneStatus(row),
            tunerA4Hz: storedTunerA4Hz(row),
            // Anything but a stored true reads as off, as the web reads it.
            keepsOffline: (try? MetaKey.keepOffline.value(in: db, as: Bool.self)) == true,
            readsListsWithAI: storedAIAllowed(row, kind: .photos) || storedAIAllowed(row, kind: .text),
            invalidChanges: (try? MetaKey.invalidChanges.value(in: db, as: Int.self)) ?? 0,
            storage: try? MetaKey.storage.value(in: db, as: StorageUsage.self),
            localAudioBytes: try RecordingFile.localAudioBytes(db))
    }

    /// The account's settings row, unless it is deleted.
    static func liveRow(_ db: Database, settingsRow: String) throws -> UserSettings? {
        try UserSettings.fetchOne(db, key: settingsRow).flatMap { $0.deletedAt == nil ? $0 : nil }
    }

    /// The row's recording quality, or the default for none or one this build does not know.
    static func quality(_ row: UserSettings?) -> String {
        row.map(\.audioQuality).flatMap { Vocabulary.audioQualities.contains($0) ? $0 : nil }
            ?? UserSettings.defaultAudioQuality
    }
}

/// What the Settings root's rows sum up, read on its own so the root holds no settings model.
struct SettingsSummaries: Equatable, Sendable {
    var instruments: Set<String>
    var audioQuality: String
    var tunerA4Hz: Int

    static func fetch(_ db: Database, settingsRow: String) throws -> SettingsSummaries {
        let row = try StoredSettings.liveRow(db, settingsRow: settingsRow)
        return SettingsSummaries(
            instruments: Set(row?.instruments ?? []), audioQuality: StoredSettings.quality(row),
            tunerA4Hz: storedTunerA4Hz(row))
    }

    /// Reads the summaries of `store`'s account as they change.
    @MainActor static func live(_ store: CrosstuneStore) -> LiveQuery<SettingsSummaries?> {
        let settingsRow = settingsID(clerkUserID: store.userID)
        return LiveQuery(store, initial: nil) { db in try fetch(db, settingsRow: settingsRow) }
    }
}

/// The settings screen's state: the musician's instruments and recording quality, this
/// device's download choice, and what sync has refused and stored. Every setting saves as it
/// changes, and shows its new value at once rather than when the store catches up.
@MainActor
@Observable
public final class SettingsModel {
    nonisolated public static let tunes = "Tunes"
    nonisolated public static let instruments = "Instruments"
    /// The help above the instruments setting, wherever it is asked.
    nonisolated public static let instrumentsHelp = "Tunes show a tuning for each instrument chosen here."
    nonisolated public static let musicServices = "Music Services"
    /// The help above the music services setting, wherever it is asked.
    nonisolated public static let musicServicesHelp =
        "Select which music services are included when searching for recordings of tunes."
    nonisolated public static let noServices = "No services selected"
    nonisolated public static let newTunes = "New tunes"
    nonisolated public static let newTunesHelp = "Every new tune starts with these. Change them on the tune."
    nonisolated public static let tuner = "Tuner"
    nonisolated public static let referencePitch = "Reference A4 pitch"
    /// How the reference pitch reads on its own, such as `A4 = 442 Hz`.
    nonisolated public static func referencePitchLabel(_ hz: Int) -> String { "A4 = \(hz) Hz" }
    /// The reference pitch beside a label that already names A4, such as `442 Hz`.
    nonisolated public static func referencePitchValue(_ hz: Int) -> String { "\(hz) Hz" }
    nonisolated public static let recording = "Recording"
    nonisolated public static let quality = "Quality"
    nonisolated public static let qualityHelp = "Higher quality makes larger files."
    nonisolated public static let channelsTitle = "Channels"
    nonisolated public static let channelsHelp =
        "Stereo needs a stereo microphone or interface, and makes files twice the size."
    nonisolated public static let keepOffline = "Download All Recordings to This Device"
    nonisolated public static let keepOfflineHelp =
        "Your recordings are always saved to your account and show up on every device you sign in on. A recording is kept on this device once you play it here. Turn this on to download every recording ahead of time, so all of them play even with no signal."
    nonisolated public static let removeDownloads = "Remove Downloaded Audio"
    nonisolated public static let removeDownloadsHelp =
        "Frees up space on this device. Your recordings stay in your account and download again when you play them. Anything not yet saved to your account is kept."
    #if os(macOS)
        nonisolated public static let appearanceHelp =
            "This applies to this device only. System follows the device when it switches."
    #else
        nonisolated public static let appearanceHelp =
            "These apply to this device only. System follows the device when it switches."
    #endif
    nonisolated public static let sync = "Sync"
    nonisolated public static let status = "Status"
    nonisolated public static let recordings = "Recordings"
    nonisolated public static let lastSynced = "Last synced"
    nonisolated public static let justNow = "Just now"
    nonisolated static let justNowInSentence = "just now"
    nonisolated public static let syncNow = "Sync Now"
    nonisolated public static let oneRejected = "1 change was rejected by the server and is only on this device."
    nonisolated public static let storage = "Storage"
    nonisolated public static let storageUsed = "Storage used"

    /// Why the last instrument toggle failed, cleared by the next one or by opening the sheet.
    public private(set) var instrumentsFailure: String?
    /// Why the last service toggle failed, cleared by the next one or by opening the sheet.
    public private(set) var searchProvidersFailure: String?
    /// Why the last quality choice failed, cleared by the next one.
    public private(set) var qualityFailure: String?
    public private(set) var playFirstFailure: String?
    /// Why the last new-tune genre choice failed, cleared by the next one.
    public private(set) var newTuneGenreFailure: String?
    /// Why the last new-tune status choice failed, cleared by the next one.
    public private(set) var newTuneStatusFailure: String?
    /// Why the last reference pitch change failed, cleared by the next one.
    public private(set) var tunerA4HzFailure: String?
    /// Why the last download choice failed, cleared by the next one.
    public private(set) var keepOfflineFailure: String?
    /// Why the last change of reading with AI failed, cleared by the next one.
    private(set) var readListsWithAIFailure: String?
    /// Why the last removal of downloaded audio failed, cleared by the next one.
    public private(set) var removeDownloadsFailure: String?
    /// Whether a removal of downloaded audio is still running.
    public private(set) var isRemovingDownloads = false
    /// Whether a sync started here is still running.
    public private(set) var isSyncing = false

    private let store: CrosstuneStore
    private let engine: SyncEngine?
    private let analytics: AnalyticsClient
    private let stored: LiveQuery<StoredSettings?>
    private var pendingInstruments: [String: PendingWrite<Bool>] = [:]
    private var pendingSearchProviders: [String: PendingWrite<Bool>] = [:]
    private var pendingQuality = PendingWrite<String>()
    private var pendingPlayFirst = PendingWrite<String>()
    private var pendingNewTuneGenre = PendingWrite<String>()
    private var pendingNewTuneStatus = PendingWrite<String>()
    private var pendingTunerA4Hz = PendingWrite<Int>()
    /// Whether the last genre write that succeeded held a genre, so a flip is judged against what
    /// was stored even when a write between fails. Writes run one at a time, so this is exact.
    @ObservationIgnored private var landedGenreSet = false
    @ObservationIgnored private var genreWritesInFlight = 0
    private var pendingKeepOffline = PendingWrite<Bool>()
    private var pendingReadsListsWithAI = PendingWrite<Bool>()
    @ObservationIgnored private(set) var lastWrite: Task<Void, Never>?
    @ObservationIgnored private var following: Task<Void, Never>?

    /// - Parameter engine: Runs a sync on request and fetches recordings once downloads are
    ///   on. Nil where there is no account, as in the sample shell.
    public init(store: CrosstuneStore, engine: SyncEngine?, analytics: AnalyticsClient = .noop) {
        self.store = store
        self.engine = engine
        self.analytics = analytics
        let settingsRow = settingsID(clerkUserID: store.userID)
        stored = LiveQuery(store, initial: nil) { db in try StoredSettings.fetch(db, settingsRow: settingsRow) }
        let stored = stored
        following = Task { [weak self] in
            for await _ in Observations({ @MainActor in stored.value }) {
                self?.storeChanged()
            }
        }
    }

    isolated deinit {
        following?.cancel()
    }

    /// Whether the store has been read. The account's settings stay hidden until it has, so a
    /// musician never sees their choices flash from empty to set.
    public var isLoaded: Bool { stored.value != nil }

    // MARK: Instruments

    public func plays(_ instrument: String) -> Bool {
        pendingInstruments[instrument]?.value ?? stored.value?.instruments.contains(instrument) ?? false
    }

    /// The instruments played, by label in vocabulary order, or "Not Set".
    nonisolated static func summary(_ instruments: [String]) -> String {
        let labels = instruments.compactMap { Vocabulary.instrumentLabels[$0] }
        return labels.isEmpty ? TuneFieldLabels.notSet : labels.joined(separator: ", ")
    }

    /// The Settings root's Tunes summary: the vocabulary's instruments `playing` holds.
    nonisolated static func instrumentsSummary(playing: (String) -> Bool) -> String {
        summary(Vocabulary.instruments.filter(playing))
    }

    /// Turns one instrument on or off. Each toggle writes only itself, so two in a row both land.
    public func setPlays(_ instrument: String, _ on: Bool) {
        instrumentsFailure = nil
        let token = pendingInstruments[instrument, default: PendingWrite()].begin(on)
        let store = store
        let chosen = Vocabulary.instruments.filter(plays)
        enqueue {
            try await Commands(store: store).toggleInstrumentSetting(
                clerkUserID: store.userID, instrument: instrument, on: on)
        } settled: { model, error in
            if let error {
                if model.pendingInstruments[instrument]?.fail(token) == true {
                    model.instrumentsFailure = failureMessage(error)
                }
            } else {
                model.pendingInstruments[instrument]?.land(
                    token, stored: model.stored.value?.instruments.contains(instrument))
                model.analytics.send(.settingChanged(.instruments(chosen)))
            }
        }
    }

    /// Forgets a refusal from the last visit to the instruments sheet.
    public func clearInstrumentsFailure() {
        instrumentsFailure = nil
    }

    // MARK: Music services

    public func searches(_ provider: String) -> Bool {
        pendingSearchProviders[provider]?.value ?? stored.value?.searchProviders.contains(provider) ?? false
    }

    /// How many of the searchable services are on, as "2 of 8", or "No services selected".
    public var searchProvidersSummary: String {
        Self.searchProvidersSummary(searchableProviders.filter(searches))
    }

    nonisolated static func searchProvidersSummary(_ providers: [String]) -> String {
        let count = searchableProviders.filter(providers.contains).count
        return count == 0 ? noServices : "\(count) of \(searchableProviders.count)"
    }

    /// Turns one service on or off. Each toggle writes only itself, so two in a row both land.
    public func setSearches(_ provider: String, _ on: Bool) {
        searchProvidersFailure = nil
        let token = pendingSearchProviders[provider, default: PendingWrite()].begin(on)
        let store = store
        let chosen = searchableProviders.filter(searches).map(LinkService.init(provider:))
        enqueue {
            try await Commands(store: store).toggleSearchProvider(
                clerkUserID: store.userID, provider: provider, on: on)
        } settled: { model, error in
            if let error {
                if model.pendingSearchProviders[provider]?.fail(token) == true {
                    model.searchProvidersFailure = failureMessage(error)
                }
            } else {
                model.pendingSearchProviders[provider]?.land(
                    token, stored: model.stored.value?.searchProviders.contains(provider))
                model.analytics.send(.settingChanged(.searchProviders(chosen)))
            }
        }
    }

    /// Forgets a refusal from the last visit to the music services sheet.
    public func clearSearchProvidersFailure() {
        searchProvidersFailure = nil
    }

    // MARK: Playing

    /// Which version a list plays when a tune has both: `recordings` or `apple_music`.
    public var playFirst: String {
        pendingPlayFirst.value ?? stored.value?.playFirst ?? UserSettings.defaultPlayFirst
    }

    public func setPlayFirst(_ choice: String) {
        playFirstFailure = nil
        let changed = choice != playFirst
        let token = pendingPlayFirst.begin(choice)
        let store = store
        enqueue {
            try await Commands(store: store).setPlayFirst(clerkUserID: store.userID, playFirst: choice)
        } settled: { model, error in
            if let error {
                if model.pendingPlayFirst.fail(token) { model.playFirstFailure = failureMessage(error) }
            } else {
                model.pendingPlayFirst.land(token, stored: model.stored.value?.playFirst)
                if changed, let choice = PlayFirst(choice) { model.analytics.send(.settingChanged(.playFirst(choice))) }
            }
        }
    }

    // MARK: New tunes

    /// The genre a new tune starts with, empty for none.
    public var newTuneGenre: String {
        pendingNewTuneGenre.value ?? stored.value?.newTuneGenre ?? ""
    }

    /// The status a new tune starts with.
    public var newTuneStatus: String {
        pendingNewTuneStatus.value ?? stored.value?.newTuneStatus ?? UserSettings.defaultNewTuneStatus
    }

    public func setNewTuneGenre(_ genre: String) {
        newTuneGenreFailure = nil
        let isSet = !genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let chosen = isSet ? genre : ""
        // With no write in flight the value shown is the stored one, which a sync may have changed.
        if genreWritesInFlight == 0 {
            landedGenreSet = !newTuneGenre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        genreWritesInFlight += 1
        let token = pendingNewTuneGenre.begin(chosen)
        let store = store
        enqueue {
            try await Commands(store: store).setNewTuneGenre(clerkUserID: store.userID, genre: chosen)
        } settled: { model, error in
            model.genreWritesInFlight -= 1
            if let error {
                if model.pendingNewTuneGenre.fail(token) { model.newTuneGenreFailure = failureMessage(error) }
            } else {
                model.pendingNewTuneGenre.land(token, stored: model.stored.value.map { $0.newTuneGenre ?? "" })
                // The genre writes on every keystroke, so only a flip between set and unset is reported.
                if isSet != model.landedGenreSet { model.analytics.send(.settingChanged(.newTuneGenreSet(isSet))) }
                model.landedGenreSet = isSet
            }
        }
    }

    public func setNewTuneStatus(_ status: String) {
        newTuneStatusFailure = nil
        let changed = status != newTuneStatus
        let token = pendingNewTuneStatus.begin(status)
        let store = store
        enqueue {
            try await Commands(store: store).setNewTuneStatus(clerkUserID: store.userID, status: status)
        } settled: { model, error in
            if let error {
                if model.pendingNewTuneStatus.fail(token) { model.newTuneStatusFailure = failureMessage(error) }
            } else {
                model.pendingNewTuneStatus.land(token, stored: model.stored.value?.newTuneStatus)
                if changed, let status = TuneStatus(status) {
                    model.analytics.send(.settingChanged(.newTuneStatus(status)))
                }
            }
        }
    }

    // MARK: Tuner

    /// The pitch the tuner takes A4 to be, in hertz.
    public var tunerA4Hz: Int {
        pendingTunerA4Hz.value ?? stored.value?.tunerA4Hz ?? UserSettings.defaultTunerA4Hz
    }

    public func setTunerA4Hz(_ hz: Int) {
        tunerA4HzFailure = nil
        let range = Vocabulary.Ranges.UserSettings.tunerA4Hz
        let hz = min(max(hz, range.lowerBound), range.upperBound)
        let changed = hz != tunerA4Hz
        let token = pendingTunerA4Hz.begin(hz)
        let store = store
        enqueue {
            try await Commands(store: store).setTunerA4Hz(clerkUserID: store.userID, hz: hz)
        } settled: { model, error in
            if let error {
                if model.pendingTunerA4Hz.fail(token) { model.tunerA4HzFailure = failureMessage(error) }
            } else {
                model.pendingTunerA4Hz.land(token, stored: model.stored.value?.tunerA4Hz)
                if changed { model.analytics.send(.settingChanged(.tunerA4Hz(hz))) }
            }
        }
    }

    // MARK: Recording

    /// The quality recordings are made at: `low`, `standard`, `high`, or `highest`.
    public var audioQuality: String {
        pendingQuality.value ?? stored.value?.audioQuality ?? UserSettings.defaultAudioQuality
    }

    public func setAudioQuality(_ quality: String) {
        qualityFailure = nil
        let changed = quality != audioQuality
        let token = pendingQuality.begin(quality)
        let store = store
        enqueue {
            try await Commands(store: store).setAudioQuality(clerkUserID: store.userID, quality: quality)
        } settled: { model, error in
            if let error {
                if model.pendingQuality.fail(token) { model.qualityFailure = failureMessage(error) }
            } else {
                model.pendingQuality.land(token, stored: model.stored.value?.audioQuality)
                if changed, let quality = AudioQuality(quality) {
                    model.analytics.send(.settingChanged(.audioQuality(quality)))
                }
            }
        }
    }

    /// A quality's name and the rate it records at, as `Standard, 64 kbps`. The rate is read from
    /// the preset itself, so changing one changes what the picker says.
    nonisolated public static func qualityLabel(_ quality: String, channels: CaptureChannels) -> String {
        let name = Vocabulary.audioQualityNames[quality] ?? quality
        guard let mono = Vocabulary.audioBitrates[quality] else { return name }
        let bitrate = CaptureChannels.bitrate(mono: mono, channels: channels.count)
        return "\(name), \(bitrate / 1000) kbps"
    }

    /// A channel choice's name in the picker.
    nonisolated public static func channelLabel(_ channels: CaptureChannels) -> String {
        switch channels {
        case .mono: "Mono"
        case .stereo: "Stereo"
        }
    }

    /// Whether this device downloads every recording ahead of time.
    public var keepsOffline: Bool {
        pendingKeepOffline.value ?? stored.value?.keepsOffline ?? false
    }

    /// Stores the download choice for this device. Turning it on starts fetching at once.
    public func setKeepsOffline(_ on: Bool) {
        keepOfflineFailure = nil
        let changed = on != keepsOffline
        let token = pendingKeepOffline.begin(on)
        let store = store
        enqueue {
            try await store.setMeta(.keepOffline, to: on)
        } settled: { model, error in
            if let error {
                if model.pendingKeepOffline.fail(token) { model.keepOfflineFailure = failureMessage(error) }
                return
            }
            model.pendingKeepOffline.land(token, stored: model.stored.value?.keepsOffline)
            if changed { model.analytics.send(.settingChanged(.downloadAll(on))) }
            if on, let engine = model.engine {
                Task { await engine.transfer() }
            }
        }
    }

    // MARK: Reading with AI

    /// Whether anything can be sent to be read with AI: photos, texts, or both.
    var readsListsWithAI: Bool {
        pendingReadsListsWithAI.value ?? stored.value?.readsListsWithAI ?? false
    }

    /// Answers for photos and texts at once.
    func setReadsListsWithAI(_ on: Bool) {
        readListsWithAIFailure = nil
        let changed = on != readsListsWithAI
        let token = pendingReadsListsWithAI.begin(on)
        // Started here, so its place among the answers in the import is the one of this press.
        let answer = AIAnswers.of(store).set(on, in: store)
        enqueue {
            try await answer.value
        } settled: { model, error in
            if let error {
                if model.pendingReadsListsWithAI.fail(token) { model.readListsWithAIFailure = failureMessage(error) }
                return
            }
            model.pendingReadsListsWithAI.land(token, stored: model.stored.value?.readsListsWithAI)
            if changed { model.analytics.send(.settingChanged(.readListsWithAI(on))) }
        }
    }

    /// How much audio this device holds, captured or downloaded.
    public var localAudioBytes: Int64 {
        stored.value?.localAudioBytes ?? 0
    }

    /// The audio on this device as `12.4 MB of audio on this device`.
    nonisolated public static func localAudioText(_ bytes: Int64) -> String {
        "\(ByteText.bytes(bytes)) of audio on this device"
    }

    /// Deletes the downloaded audio of every ready recording. A recording not yet on the server
    /// keeps its audio. Returns the write, which settles once the failure, if any, is set.
    @discardableResult
    public func removeDownloads() -> Task<Void, Never> {
        guard !isRemovingDownloads else { return lastWrite ?? Task {} }
        removeDownloadsFailure = nil
        isRemovingDownloads = true
        let store = store
        return enqueue {
            try await Commands(store: store).clearDownloadedAudio()
        } settled: { model, error in
            model.isRemovingDownloads = false
            if let error { model.removeDownloadsFailure = failureMessage(error) }
        }
    }

    // MARK: Sync and storage

    /// What the server refused, or nil when it has refused nothing.
    public var rejectedMessage: String? {
        Self.rejectedMessage(count: stored.value?.invalidChanges ?? 0)
    }

    nonisolated static func rejectedMessage(count: Int) -> String? {
        switch count {
        case ..<1: nil
        case 1: oneRejected
        default: "\(groupedThousands(count)) changes were rejected by the server and are only on this device."
        }
    }

    /// Runs a sync now, or once more after the one in flight. Returns whether the run ended
    /// clean: a sync never throws, so a failure shows only in the status it leaves.
    @discardableResult
    public func syncNow() async -> Bool {
        guard let engine, !isSyncing else { return false }
        isSyncing = true
        defer { isSyncing = false }
        await engine.sync()
        return !Self.endsInFailure(engine.status)
    }

    /// Whether a run that leaves `status` failed, as the Status row then says.
    nonisolated static func endsInFailure(_ status: SyncStatus) -> Bool {
        switch status {
        case .error, .offline, .unauthorized, .updateRequired: true
        case .idle, .syncing: false
        }
    }

    /// What the Status row says. A required update outlasts every run, which ends offline.
    nonisolated public static func statusText(_ status: SyncStatus, updateRequired: Bool) -> String {
        (updateRequired ? .updateRequired : status).label
    }

    /// How long ago the last sync finished, in words.
    nonisolated public static func lastSyncedText(
        _ date: Date, now: Date, locale: Locale = .current, inSentence: Bool = false
    ) -> String {
        if now.timeIntervalSince(date) < 60 { return inSentence ? justNowInSentence : justNow }
        // The anchor is the date described; the value formatted is the moment it is told from.
        return now.formatted(
            Date.AnchoredRelativeFormatStyle(
                anchor: date, presentation: .named, unitsStyle: .wide, locale: locale,
                capitalizationContext: inSentence ? .middleOfSentence : .unknown))
    }

    /// The account's storage usage, once the server has reported it.
    public var storage: StorageUsage? { stored.value?.storage }

    /// The storage usage with the plan's quota in place of the reported one. Used bytes always
    /// come from the server.
    public func storage(plan: Plan) -> StorageUsage? {
        storage?.measured(against: plan)
    }

    /// The share of the quota spent, from 0 to 1.
    nonisolated public static func storageFraction(_ usage: StorageUsage) -> Double {
        guard usage.quotaBytes > 0 else { return 0 }
        return min(1, max(0, Double(usage.usedBytes) / Double(usage.quotaBytes)))
    }

    // MARK: Writes

    /// Runs writes one after another, so two quick choices land in the order they were made.
    @discardableResult
    private func enqueue(
        _ write: @escaping @Sendable () async throws -> Void,
        settled: @escaping @MainActor (SettingsModel, (any Error)?) -> Void
    ) -> Task<Void, Never> {
        let previous = lastWrite
        let task = Task { [weak self] in
            await previous?.value
            var failure: (any Error)?
            do {
                try await write()
            } catch {
                failure = error
            }
            guard let self else { return }
            settled(self, failure)
        }
        lastWrite = task
        return task
    }

    private func storeChanged() {
        for instrument in pendingInstruments.keys {
            pendingInstruments[instrument]?.storeChanged()
        }
        for provider in pendingSearchProviders.keys {
            pendingSearchProviders[provider]?.storeChanged()
        }
        pendingQuality.storeChanged()
        pendingPlayFirst.storeChanged()
        pendingNewTuneGenre.storeChanged()
        pendingNewTuneStatus.storeChanged()
        pendingTunerA4Hz.storeChanged()
        pendingKeepOffline.storeChanged()
        pendingReadsListsWithAI.storeChanged()
    }
}
