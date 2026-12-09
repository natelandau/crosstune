import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneCommands
import CrosstuneDiagnostics
import CrosstuneRecording
import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import Observation

/// What is loaded in the player, shared by every screen that can start playback. At most one
/// item is loaded, and it stays loaded while the musician browses until they close it. Only one
/// thing plays at a time: loading a recording takes a link's player away, and loading a link
/// stops a recording.
///
/// A loaded recording plays its row's trim, speed, pitch, and isolate setting, and follows each
/// as it changes without reloading. Speed, pitch, and isolate changed here play at once and are
/// written to the row once they settle, so a slider dragged through dozens of values writes one
/// change.
@MainActor
@Observable
public final class PlayerModel {
    /// Finds a recording's audio file on this device, fetching it first when it is not here.
    /// Nil when there is nothing to play.
    public typealias AudioSource = @MainActor (_ recordingID: String) async -> RecordingAudioFile?
    /// Writes a recording's settled speed, pitch, or isolate setting to its row.
    public typealias SettingsWriter =
        @MainActor (_ recordingID: String, _ change: PlaybackSettings) async throws -> Void
    /// Writes whether a recording's audio is mono, as measured on this device, to its row.
    public typealias MonoWriter = @MainActor (_ recordingID: String, _ isMono: Bool) async throws -> Void

    /// The loaded item, or nil when nothing is loaded.
    public internal(set) var item: PlayerItem?
    /// Whether the loaded link's player shows in full, as a link in its provider's embed does on
    /// iPhone and iPad. One request shared by every window, which only the window that made it
    /// answers; see ``showsExpanded(in:)``. A recording never shows in full: its page opens in
    /// the window's navigation instead.
    public var isExpanded = false {
        didSet {
            guard oldValue && !isExpanded else { return }
            expandedWindow = nil
        }
    }
    /// The window that asked for the player in full, or nil when any window may show it.
    public internal(set) var expandedWindow: UUID?
    /// The recording screen whose visit is open.
    @ObservationIgnored private var visitScreen: UUID?
    /// The recording pages on show, which a window's dock or player bar gives way to while one
    /// shows the loaded recording; see ``pagePlays(in:)``.
    var shownPages: [UUID: ShownPage] = [:]
    /// What of each page in ``shownPages`` is on screen, and what the page does as it leaves.
    @ObservationIgnored var pageSurfaces: [UUID: PageSurfaces] = [:]
    /// The window of each page in ``shownPages`` whose trim or split screen is on screen; see
    /// ``editsRecording(in:)``.
    var editorWindows: [UUID: UUID?] = [:]
    /// The page whose play or editor loaded the item, which stops it as the page leaves. Nil once
    /// anything loads from elsewhere.
    var owningPage: UUID?
    /// Takes the pages with nothing on screen off show, on the main actor's next turn.
    @ObservationIgnored var pageLeaving: Task<Void, Never>?
    /// Where a recording page was last asked for, which its practice visit reports.
    @ObservationIgnored var pageSource = ActionSource.player
    /// The loaded recording's loops, the selected one, and Repeat.
    public let loops: LoopPlayback
    /// The state of the loaded recording's audio; nil unless a recording is loaded.
    public private(set) var recordingAudio: RecordingAudio?
    /// Why the last change to the loaded recording, a speed, a pitch, or a delete, did not
    /// land, until the next change. Shown wherever the player is, so it outlasts the screen
    /// that made the change.
    public internal(set) var failure: String?
    /// The queue driving the player, while one does. Weak, so a queue that goes away lets the
    /// player carry on as it was.
    public weak var queue: (any PlayerQueue)?
    /// Called when something loads outside a queue, so a playlist's leftover message can go.
    @ObservationIgnored public var onPlayedOutsideQueue: (@MainActor () -> Void)?
    /// What the loaded queued recording shows on the system's Now Playing surfaces, which the
    /// item's own title would otherwise replace. Nil outside a queue.
    @ObservationIgnored var queuedNowPlaying: NowPlaying?
    /// Whether MusicKit holds the loaded song as a guard queue, which only a queue watches.
    @ObservationIgnored var loadedGuarded = false
    /// The background reload that frees a guarded song once its queue has left.
    @ObservationIgnored private var releasing: Task<Void, Never>?
    /// Plays a loaded recording's audio.
    public let audio: any AudioPlayback
    /// Plays Apple Music links in full; nil plays every link in its embed.
    public let appleMusic: AppleMusic?
    /// How the loaded link plays; nil unless a link is loaded.
    public internal(set) var linkAudio: LinkAudio?
    /// Where a recording's audio comes from. The shell sets it once it has a store; until then
    /// a recording has no audio to play, and a recording loaded before it arrives looks again.
    @ObservationIgnored public var audioSource: AudioSource? {
        didSet {
            guard let item, item.kind == .recording, recordingAudio != .loaded else { return }
            loadAudio(item, at: pendingStart, playing: !loadsPaused)
        }
    }
    /// Where settled speed, pitch, and isolate changes go. The shell sets it; without it they
    /// only play.
    @ObservationIgnored public var saveSettings: SettingsWriter?
    /// Where a mono flag measured here goes. The shell sets it; without it the flag only plays.
    @ObservationIgnored public var saveMono: MonoWriter?

    /// Whether a recording is being recorded, when nothing may play: playback would change the
    /// audio session under the microphone, or be recorded into the recording. The shell answers it
    /// from every window's record sheet; the audio player also stays silent during a recording.
    @ObservationIgnored public var isCapturing: @MainActor () -> Bool = { false }
    /// Tells a tuner that yielded the session to a song that it did not start; a test watches it.
    @ObservationIgnored var playbackDidNotStart: @MainActor () -> Void = { TunerInput.playbackDidNotStart() }

    /// The open store's plan, which the app sets as each store opens. A recording it holds back does
    /// not load. One already loaded closes, or gives way to its queue's next track, when the limit
    /// changes. Nil holds nothing back.
    @ObservationIgnored public var plan: PlanModel? {
        didSet {
            guard plan !== oldValue else { return }
            followPlan()
        }
    }
    /// Follows the plan's limit, so a recording a new limit holds back closes then.
    @ObservationIgnored private var followingPlan: Task<Void, Never>?

    /// The recordings that play: those the plan plays, and the loaded one.
    public var playing: PlayingRecordings { plan.playing.keeping(loadedIn: self) }

    /// How long a speed or pitch holds still before it is written.
    @ObservationIgnored var settleDelay: Duration = .seconds(1)
    /// Waits out ``settleDelay`` and ``decisionTimeout``.
    @ObservationIgnored var sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    /// Logs each play and recording screen visit.
    @ObservationIgnored let activity: PlayerActivity
    let analytics: AnalyticsClient
    /// Notes the player's recording coming and going, so a crash report shows what led up to it.
    let diagnostics: DiagnosticsClient
    /// Follows the state the activity log times.
    @ObservationIgnored private var following: Task<Void, Never>?
    /// Whether the queue hears each track's end, as it does from loading a track until it leaves.
    @ObservationIgnored private var queueHearsTrackEnds = false
    /// Where ``endPlayback(atSourceMs:)`` ends playback early, nil at the trim end.
    @ObservationIgnored private var playbackEndMs: Int64?
    /// Where plays and practice sessions are written. The shell sets it; without it nothing is.
    /// One for another store drops the play under way.
    @ObservationIgnored public var activityWriter: ActivityWriter? {
        didSet { activity.setWriter(activityWriter) }
    }

    @ObservationIgnored private(set) var fetch: Task<Void, Never>?
    /// Asking for access and finding the loaded Apple Music link's track.
    @ObservationIgnored var deciding: Task<Void, Never>?
    /// Set while a link is decided to load it paused rather than start it, as when the tuner
    /// opens; each decision starts with it clear.
    @ObservationIgnored var holdsAutoplay = false
    /// Ends a decision that the network holds up, so the link falls back to its embed.
    @ObservationIgnored var deadline: Task<Void, Never>?
    /// How long finding and starting an Apple Music track may take before the embed plays
    /// instead. The access prompt does not count, since it waits on the musician.
    @ObservationIgnored var decisionTimeout: Duration = .seconds(10)
    /// Where the recording whose audio is still being fetched starts once it loads, and whether
    /// it loads paused, so a load tried again keeps both.
    @ObservationIgnored private var pendingStart: TimeInterval?
    @ObservationIgnored private var loadsPaused = false
    /// True from a ``loadPaused(_:source:page:)`` that loaded the recording until its audio first plays.
    @ObservationIgnored private(set) var loadedUnplayed = false
    /// The file the audio player holds, and its full length before any window.
    @ObservationIgnored var loadedFile: (audio: RecordingAudioFile, duration: TimeInterval?)?
    /// Changes made here that the row does not hold yet. Each wins over the row until the row
    /// catches up, or until a value from elsewhere lands once it is no longer settling.
    var edits = PlaybackSettings()
    @ObservationIgnored var settling: [PlaybackSetting: Task<Void, Never>] = [:]
    /// Settled writes under way, so leaving the store can wait for them.
    @ObservationIgnored var writing: [UUID: Task<Void, Never>] = [:]
    /// Settings that play in place of the row's and the edits, by recording, such as the trim
    /// screen's ``PlaybackSettings/normal``.
    var held: [String: PlaybackSettings] = [:]
    /// What the audio player was last told, so a change that plays the same is not sent again.
    @ObservationIgnored var applied: [PlaybackSetting: Int] = [:]
    /// The isolate setting and mono flag the audio player was last told.
    @ObservationIgnored var appliedIsolate: AppliedIsolate?
    /// The settings the last recording let go of played with, kept for a screen that reports
    /// them after the player has moved on.
    @ObservationIgnored var settingsLeft: (id: String, settings: PlayedSettings)?
    /// The screens that show the isolate outline, which holds the isolate unit engaged.
    @ObservationIgnored var outlineRequesters: Set<UUID> = []
    /// The loaded recording's mono flag as measured here, until its row holds one.
    var measuredMono: Bool?
    /// Mono measurements under way, by recording.
    @ObservationIgnored var measuring: [String: Task<Void, Never>] = [:]

    /// The loaded item's title, or nil when nothing is loaded.
    public var title: String? { item?.title }

    public var isLoaded: Bool { item != nil }

    /// The loaded link's embed, only while the embed is what plays it.
    public var embed: Embed? { linkAudio == .embed ? item?.link?.embed : nil }

    /// The MusicKit player while it plays the loaded link.
    public var music: (any MusicPlayback)? { linkAudio == .native ? appleMusic?.player : nil }

    /// Whether the bar carries play and pause: a recording, or a link MusicKit plays.
    public var playsInBar: Bool { item?.kind == .recording || linkAudio == .native }

    /// What play, pause, and skip act on: the link MusicKit plays, or the loaded recording once
    /// its audio plays. Nil while nothing here can be played, such as a link in its embed.
    public var transport: (any PlaybackTransport)? {
        if let music { return music }
        guard recordingAudio == .loaded, !audio.hasFailed else { return nil }
        return audio
    }

    /// The loaded recording's speed, with a change made here ahead of its row.
    public var speedPercent: Int { value(.speed) }
    /// The loaded recording's pitch shift in cents, with a change made here ahead of its row.
    public var pitchCents: Int { value(.pitch) }
    /// The loaded recording's isolate setting, with a change made here ahead of its row.
    public var isolate: IsolateSetting { value(.isolate) }
    /// Whether the loaded recording's audio is mono: its row's flag, else the one measured
    /// here. Nil while unknown.
    public var isMono: Bool? { item?.recording?.isMono ?? measuredMono }
    /// The isolate setting as it sounds, which an unknown mono flag reads as stereo.
    public var effectiveIsolate: IsolateSetting { isolate.effective(isMono: isMono == true) }

    /// - Parameters:
    ///   - audio: Plays recordings; nil is the device's player.
    ///   - appleMusic: Plays Apple Music links in full; nil plays every link in its embed.
    ///   - clock: Measures how long each play and practice session plays. It stops while the
    ///     device sleeps, so a sleep never counts as playing time.
    ///   - now: The wall clock each play and practice session is stamped with.
    public init(
        audio: (any AudioPlayback)? = nil, appleMusic: AppleMusic? = nil,
        clock: @escaping @MainActor () -> SuspendingClock.Instant = { .now },
        now: @escaping @MainActor () -> Date = Date.init, analytics: AnalyticsClient = .noop,
        diagnostics: DiagnosticsClient = .noop
    ) {
        self.analytics = analytics
        self.diagnostics = diagnostics
        self.audio = audio ?? AudioPlayer(isCapturing: { Recorder.hasActiveCapture })
        self.appleMusic = appleMusic
        loops = LoopPlayback(audio: self.audio, analytics: analytics)
        activity = PlayerActivity(clock: clock, now: now, analytics: analytics)
        self.audio.onTrackEnd = { [weak self] end in self?.trackEnded(end) }
        self.audio.onSystemCommand = { [weak self] in self?.activity.systemCommand() }
        appleMusic?.player.onTrackEnd = { [weak self] end in self?.trackEnded(end) }
        following = Task { [weak self] in
            for await snapshot in Observations({ @MainActor [weak self] in self?.activitySnapshot }) {
                guard let snapshot else { continue }
                if snapshot.playing, self?.loadedUnplayed == true { self?.loadedUnplayed = false }
                self?.activity.feed(snapshot)
            }
        }
    }

    isolated deinit {
        following?.cancel()
        followingPlan?.cancel()
    }

    /// Whether the player takes `item`.
    private func planPlays(_ item: PlayerItem) -> Bool {
        item.kind != .recording || playing.plays(item.id)
    }

    /// Lets go of a loaded recording that the plan holds back once its limit changes, the first read
    /// included. A row added, deleted, or synced never interrupts the loaded recording, even when it
    /// takes that recording's place.
    private func followPlan() {
        followingPlan?.cancel()
        followingPlan = nil
        guard let plan else { return }
        followingPlan = Task { [weak self] in
            var judgedLimit: Int?
            for await playing in Observations({ @MainActor in plan.playing }) {
                guard playing.limit != judgedLimit else { continue }
                judgedLimit = playing.limit
                guard let self, let item = self.item, item.kind == .recording, playing.holdsBack(item.id)
                else { continue }
                self.dropGoneItem()
            }
        }
    }

    /// What the activity log follows, read from the transport that plays the loaded item.
    var activitySnapshot: ActivitySnapshot {
        let transport = transport
        let playing = transport?.isPlaying == true
        // Read only once stopped, so a playing position's every tick does not wake the log.
        let atEnd =
            !playing
            && transport.map { transport in transport.duration.map { transport.elapsed >= $0 - 1 } ?? false }
                ?? false
        return ActivitySnapshot(
            loaded: loadedSubject, playing: playing,
            lengthMs: transport?.duration.map { Int64(($0 * 1000).rounded()) } ?? 0,
            speedPercent: speedPercent, pitchCents: pitchCents, isolateDefault: effectiveIsolate.isDefault,
            trimming: item.map { held[$0.id] != nil } ?? false,
            loopID: loops.isRepeating ? loops.selectedID : nil, atEnd: atEnd)
    }

    private var loadedSubject: PlaySubject? {
        item.map { PlaySubject(kind: $0.kind, id: $0.id) }
    }

    private func trackEnded(_ end: TrackEnd) {
        diagnostics.note(.playbackEnded)
        // An early end is the Split screen's stop on a cut, not the recording finishing.
        guard playbackEndMs == nil else { return }
        activity.trackEnded(end)
        if queueHearsTrackEnds { queue?.playerTrackEnded(end) }
    }

    /// The recording screen `screen` shows `recordingID`, whose row is `recording` when the
    /// caller has it: its time there is one visit, logged as practice or as a play once it closes.
    func screenOpened(_ recordingID: String, recording: Recording? = nil, by screen: UUID? = nil) {
        visitScreen = screen
        let row = recording ?? item?.recording.flatMap { $0.id == recordingID ? $0 : nil }
        activity.screenOpened(
            recordingID, kind: row.map { PlaybackKind(RecordingOrigin($0)) } ?? .recorded,
            tune: row.map { .known($0.tuneID) } ?? .lookUp, source: pageSource, loaded: loadedSubject,
            with: activitySnapshot)
    }

    /// The recording screen `screen` has gone. Only the screen that opened the visit last ends
    /// it, since another window's screen can go after this one has taken the visit over.
    func screenClosed(by screen: UUID? = nil) {
        guard screen == visitScreen else { return }
        diagnostics.note(.recordingScreenClosed)
        visitScreen = nil
        activity.screenClosed(loaded: loadedSubject, with: activitySnapshot)
    }

    /// The app has gone to the background, and may never come back: a paused play and an open
    /// recording screen visit are written now.
    public func leftForeground() {
        activity.leftForeground(loaded: loadedSubject, with: activitySnapshot)
    }

    /// The app is quitting: the open play and recording screen visit end as closed, reported now
    /// so the caller's flush sends them. Unlike the background, playing audio keeps nothing open.
    public func appQuitting() {
        activity.appQuitting()
    }

    /// Whether `kind` with `id` is the loaded item.
    public func holds(_ kind: PlayerItem.Kind, id: String) -> Bool {
        item?.kind == kind && item?.id == id
    }

    /// Loads an item and starts it, in place of whatever was loaded. Only a play, or
    /// ``loadPaused(_:source:page:)`` of a recording, loads the player; opening a page never does. A
    /// link in its embed opens in full, since its provider's player is what plays it; a recording
    /// and a link MusicKit plays play from the bar, and a tap on the one already loaded resumes
    /// it, carrying on its play. A recording loaded here starts `at` seconds into its trim when
    /// given. `origin` is where the play is logged as asked for, and `source` where it is
    /// reported as started from. Refused, returning false, while a recording is being recorded,
    /// and for a recording the plan holds back. A play from a recording page
    /// passes the page, which then owns the playback.
    @discardableResult
    public func play(
        _ item: PlayerItem, at position: TimeInterval? = nil, origin: PlayOrigin = .dock,
        source: ActionSource = .player, page: UUID? = nil
    ) -> Bool {
        load(item, at: position, origin: origin, playing: true, source: source, page: page)
    }

    /// Loads a recording paused at its start, in place of whatever was loaded, as the trim and
    /// split editors need its audio. Refused, returning false, as ``play(_:at:origin:source:page:)``
    /// is.
    @discardableResult
    public func loadPaused(_ item: PlayerItem, source: ActionSource = .recording, page: UUID? = nil) -> Bool {
        guard item.kind == .recording, load(item, at: nil, origin: .dock, playing: false, source: source, page: page)
        else {
            return false
        }
        loadedUnplayed = true
        return true
    }

    /// Unloads recording `id` where ``loadPaused(_:source:page:)`` loaded it and it has not played
    /// since, so an editor opened and closed without a play leaves nothing loaded.
    public func closeIfUnplayed(_ id: String) {
        guard loadedUnplayed, holds(.recording, id: id), transport?.isPlaying != true else { return }
        close()
    }

    private func load(
        _ item: PlayerItem, at position: TimeInterval?, origin: PlayOrigin, playing: Bool, source: ActionSource,
        page: UUID?
    ) -> Bool {
        guard !isCapturing(), planPlays(item) else { return false }
        loadedUnplayed = false
        owningPage = page
        let same = holds(item.kind, id: item.id)
        activity.begin(
            PlaySubject(kind: item.kind, id: item.id), origin: origin,
            attribution: PlayAttribution(item, source: source, queue: .single, trigger: .chosen), keepsSame: same)
        // A queued song sits in a guard queue that reports to the queue; resuming it after the
        // queue is let go would pause on a guard copy, so it loads again unguarded.
        let queued = queue != nil || audio.holdsSession
        leaveAttachedQueue()
        onPlayedOutsideQueue?()
        if same, !queued, !loadedGuarded, let music {
            music.play()
            return true
        }
        stopAudio()
        loops.reset(forgettingRows: !same)
        self.item = item
        expandedWindow = nil
        if item.kind == .recording {
            isExpanded = false
            loadAudio(item, at: position, playing: playing)
        } else {
            startLink(item)
        }
        return true
    }

    /// Loads `item` for the queue and starts it, in place of whatever was loaded, even when it is
    /// the item already loaded: a queue's repeat and restart need the track loaded afresh, and a
    /// song's guard queue is spent once it reports an end. The player stays shown in full or not
    /// as it was, since the queue's controls live there. A track that cannot play here, which
    /// never falls back to an embed, closes the item and reaches
    /// ``PlayerQueue/playerCouldNotPlay(wasPaused:)``. Refused, returning false, while a recording is being
    /// recorded, and for a recording the plan holds back. With `autoplay` false,
    /// the item loads paused at its start. Each load is a new play, logged as asked for
    /// from `origin` and reported as a list's track that `trigger` started.
    @discardableResult
    public func playQueued(
        _ item: PlayerItem, nowPlaying: NowPlaying, autoplay: Bool = true, origin: PlayOrigin = .dock,
        trigger: PlaybackTrigger
    ) -> Bool {
        loadQueued(item, nowPlaying: nowPlaying, autoplay: autoplay, origin: origin, trigger: trigger, keepsPlay: false)
    }

    /// ``playQueued(_:nowPlaying:autoplay:origin:trigger:)``, carrying on the open play when
    /// `keepsPlay` and it is of `item`.
    func loadQueued(
        _ item: PlayerItem, nowPlaying: NowPlaying, autoplay: Bool, origin: PlayOrigin, trigger: PlaybackTrigger,
        keepsPlay: Bool
    ) -> Bool {
        guard !isCapturing(), planPlays(item) else { return false }
        loadedUnplayed = false
        owningPage = nil
        let same = holds(item.kind, id: item.id)
        activity.begin(
            PlaySubject(kind: item.kind, id: item.id), origin: origin,
            attribution: PlayAttribution(item, source: .list, queue: .playlist, trigger: trigger),
            keepsSame: keepsPlay)
        stopAudio()
        loops.reset(forgettingRows: !same)
        self.item = item
        queuedNowPlaying = nowPlaying
        audio.holdsSession = true
        audio.skipsByInterval = false
        queueHearsTrackEnds = true
        if item.kind == .recording {
            loadAudio(item, playing: autoplay)
        } else {
            startQueuedSong(item, autoplay: autoplay)
        }
        return true
    }

    /// Detaches the queue, which has finished or been replaced, and lets go of what it held,
    /// leaving the loaded item as it is. The queue is not told: it is the one leaving.
    public func leaveQueue() {
        detachQueue()
        releaseGuard()
    }

    /// A song left loaded when the queue goes has no one watching its guard queue, so play and
    /// the bar would resume a copy. It loads again in the background, unguarded and paused at
    /// its start. Nothing the musician sees changes meanwhile, and a failed load leaves the
    /// guard queue as it was. Any play, close, or new load takes over and cancels it.
    func releaseGuard() {
        guard loadedGuarded, queue == nil, linkAudio == .native, let item, let kind = item.link?.appleMusic,
            let appleMusic
        else { return }
        let id = item.id
        releasing?.cancel()
        releasing = Task { [weak self] in
            guard await appleMusic.player.load(kind, guarded: false) else { return }
            guard let self, !Task.isCancelled, holds(.link, id: id), linkAudio == .native else { return }
            loadedGuarded = false
            releasing = nil
        }
    }

    private func detachQueue() {
        queue = nil
        queuedNowPlaying = nil
        queueHearsTrackEnds = false
        audio.skipsByInterval = true
        audio.holdsSession = false
        audio.releaseSession()
    }

    private func leaveAttachedQueue() {
        guard queue != nil || audio.holdsSession else { return }
        queue?.playerLeftQueue()
        detachQueue()
    }

    /// The expand control on the dock and the player bar: opens the loaded recording's page on
    /// Listen through `recordingPage`, or the loaded link's tune page through `tune`, since a
    /// link has no page of its own. Playback is left as it is.
    func openLoaded(recordingPage: RecordingPageOpener?, tune: IDOpener?, source: ActionSource) {
        guard let item else { return }
        switch item.kind {
        case .recording: recordingPage?(item.id, tab: .listen, source: source)
        case .link: if let tuneID = item.link?.tuneID { tune?(tuneID) }
        }
    }

    /// Whether `window` shows the player in full: only the window that asked for it, so every
    /// other window sharing this player carries on as it was.
    public func showsExpanded(in window: UUID?) -> Bool {
        guard isExpanded else { return false }
        guard let expandedWindow, let window else { return true }
        return expandedWindow == window
    }

    /// Unloads the item, which stops it and takes the player off screen.
    public func close() {
        diagnostics.note(.playerClosed)
        unloadItem()
        leaveAttachedQueue()
    }

    func unloadItem(keepsExpansion: Bool = false) {
        activity.itemGone()
        queuedNowPlaying = nil
        stopAudio()
        loops.reset(forgettingRows: true)
        item = nil
        owningPage = nil
        loadedUnplayed = false
        if !keepsExpansion { isExpanded = false }
    }

    /// Tries the loaded recording's audio again after it could not be found or fetched.
    public func retryAudio() {
        guard let item, item.kind == .recording, recordingAudio == .unavailable else { return }
        loadAudio(item, at: pendingStart, playing: !loadsPaused)
    }

    /// Lets go of the store the player writes to: changes still settling and the play under way
    /// are dropped rather than written to a store that is closing, and the player closes.
    public func leaveStore() {
        activityWriter = nil
        cancelSettling()
        saveSettings = nil
        saveMono = nil
        close()
    }

    /// Deletes the loaded recording with `delete`. The audio player lets go of the file first;
    /// when the delete fails, the recording loads again where it was and the failure shows.
    public func deleteLoadedRecording(_ delete: () async throws -> Void) async {
        guard let item, item.kind == .recording else { return }
        let id = item.id
        // A recording being deleted has nowhere to write its speed, pitch, or isolate setting.
        cancelSettling()
        isExpanded = false
        let position = audio.elapsed
        let wasPlaying = audio.isPlaying
        fetch?.cancel()
        if recordingAudio == .loaded { audio.unload() }
        loops.audioGone()
        recordingAudio = .fetching
        loadedFile = nil
        applied = [:]
        appliedIsolate = nil
        do {
            try await delete()
            if holds(.recording, id: id) { close() }
        } catch {
            guard holds(.recording, id: id) else { return }
            failure = failureMessage(error)
            loadAudio(self.item ?? item, at: position, playing: wasPlaying)
        }
    }

    /// Fetches and loads `item`'s audio, then plays it from the start, or from `position` and
    /// only if `playing`.
    private func loadAudio(_ item: PlayerItem, at position: TimeInterval? = nil, playing: Bool = true) {
        fetch?.cancel()
        recordingAudio = .fetching
        pendingStart = position
        loadsPaused = !playing
        let source = audioSource
        let id = item.id
        fetch = Task { [weak self] in
            let file = await source?(id)
            guard let self, !Task.isCancelled, holds(.recording, id: id) else { return }
            guard let file else {
                guard queuedNowPlaying != nil else {
                    recordingAudio = .unavailable
                    return
                }
                queuedItemCannotPlay()
                return
            }
            start(file, self.item ?? item)
            pendingStart = nil
            loadsPaused = false
            if queuedNowPlaying != nil, audio.hasFailed {
                queuedItemCannotPlay()
                return
            }
            if let position { audio.seek(to: position) }
            // A recording started while the audio was fetched keeps the microphone to itself.
            if playing && !isCapturing() { audio.play() }
        }
    }

    /// Loads `file` paused at its start, playing `item`'s trim, speed, pitch, and isolate
    /// setting, and measures whether it is mono when its row does not say. `keepLoop` keeps
    /// Repeat on through a new file of the same recording.
    func start(_ file: RecordingAudioFile, _ item: PlayerItem, keepLoop: Bool = false) {
        audio.load(file.url, nowPlaying: nowPlaying(for: item), keepLoop: keepLoop)
        playbackEndMs = nil
        loadedFile = (file, audio.duration)
        applied = [:]
        appliedIsolate = nil
        recordingAudio = .loaded
        diagnostics.note(.recordingLoaded)
        guard let row = item.recording else { return }
        if let window = window(row) { audio.setWindow(window) }
        for setting in PlaybackSetting.allCases { apply(setting) }
        loops.audioReady(trimStartMs: row.trimStartMs)
        measureMonoIfUnknown(row, url: file.url)
    }

    /// The queue's own title while one drives the player, otherwise `item`'s.
    func nowPlaying(for item: PlayerItem) -> NowPlaying {
        queuedNowPlaying ?? NowPlaying(title: item.title, tuneTitle: item.tuneTitle)
    }

    /// Ends the loaded recording's playback exactly at `sourceMs` on its source timeline, before
    /// its trim end, or at the trim end again when nil. The window keeps its start, so positions
    /// still count from the trim start.
    func endPlayback(atSourceMs sourceMs: Int64?) {
        guard sourceMs != playbackEndMs, let row = item?.recording, let full = window(row) else { return }
        playbackEndMs = sourceMs
        let end = sourceMs.map { full.from + TimeInterval($0 - row.trimStartMs) / 1000 }
        audio.setWindow(end.map { PlaybackWindow(from: full.from, to: min(full.to, $0)) } ?? full)
    }

    func window(_ row: Recording) -> PlaybackWindow? {
        guard let loadedFile else { return nil }
        // A file whose length is unknown has failed to open; the window's end is then the row's.
        return PlaybackWindow.make(
            recording: row, file: loadedFile.audio.file, fileDuration: loadedFile.duration ?? .infinity)
    }

    func stopAudio() {
        flushSettings()
        if let id = item?.recording?.id {
            settingsLeft = (id, PlayedSettings(speedPercent: speedPercent, pitchCents: pitchCents, isolate: isolate))
        }
        fetch?.cancel()
        fetch = nil
        finishDeciding()
        if linkAudio == .native || linkAudio == .deciding { appleMusic?.player.stop() }
        linkAudio = nil
        loadedGuarded = false
        releasing?.cancel()
        releasing = nil
        if recordingAudio == .loaded { audio.unload() }
        recordingAudio = nil
        loadedFile = nil
        applied = [:]
        edits = PlaybackSettings()
        appliedIsolate = nil
        measuredMono = nil
        held = [:]
        failure = nil
    }
}

extension PlayingRecordings {
    /// Keeps the recording `player` holds playing. Ask this for what a recording's own controls and
    /// page offer; ask the plan's own set for what a new addition, list, or limit change does.
    @MainActor
    func keeping(loadedIn player: PlayerModel?) -> PlayingRecordings {
        keeping(loaded: player?.item.flatMap { $0.kind == .recording ? $0.id : nil })
    }
}
