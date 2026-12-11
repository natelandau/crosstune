import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneCommands
import CrosstuneStore
import Foundation
import GRDB
import Observation
import os

public enum PlaybackQueueText {
    /// Shown once every remaining item in a queue has failed to play in a row.
    public static let nothingLeft = "Nothing left in this list can play"
}

/// A list's tunes or a tune page's sources playing through: their order, a list's repeat and
/// shuffle, and the player it drives one item at a time. Each item is resolved when its turn
/// comes, so a pin or setting changed during play takes effect from the next item.
@MainActor
@Observable
public final class PlaybackQueue: PlayerQueue {
    /// What the queue plays for one item, and the title the bar and Now Playing show for it: for
    /// a list, the tune's title in place of the source's own name.
    public struct Turn: Hashable, Sendable {
        public let title: String
        public let item: PlayerItem

        public init(title: String, item: PlayerItem) {
            self.title = title
            self.item = item
        }
    }

    /// Turns an item of a source into what plays now, or nil to skip it. Set by the shell.
    @ObservationIgnored public var resolve: @MainActor (_ source: QueueSource, _ key: QueueKey) async -> Turn? = {
        _, _ in nil
    }
    /// Whether this device can reach the network now, which decides what a tune page's sources
    /// can play. Set by the shell.
    @ObservationIgnored public var isOnline: @MainActor () -> Bool = { true }
    public private(set) var source: QueueSource?
    /// The list's name or the tune's title.
    public private(set) var sourceName: String?
    public private(set) var currentKey: QueueKey?
    /// The title of the item the player holds, once it has loaded.
    public private(set) var title: String?
    /// The current item's place in the play order, counting from 1.
    public private(set) var position = 0
    public private(set) var count = 0
    /// Why the last queue stopped on its own, until another starts or this one is ended.
    public private(set) var endMessage: String?
    /// The musician's repeat and shuffle for lists, kept while a tune page plays without them.
    private var listRepeat: RepeatMode
    private var listShuffled: Bool

    public var isActive: Bool { source != nil }
    /// The list playing, nil while a tune page or nothing plays.
    public var listID: String? {
        if case .list(let id) = source { id } else { nil }
    }
    /// Off while a tune page plays, which has no repeat.
    public var repeatMode: RepeatMode { source.map { Self.playedRepeat(listRepeat, for: $0) } ?? listRepeat }
    /// False while a tune page plays, which has no shuffle.
    public var isShuffled: Bool { source?.hasShuffleAndRepeat == false ? false : listShuffled }
    /// The item a skip moves to, or nil when there is none or a shuffle has not picked it yet.
    public var nextKey: QueueKey? { order?.upcoming(repeat: repeatMode) }
    /// Whether next moves to another item. A tune page never wraps, so its last source has none.
    public var canGoNext: Bool { order?.hasNext(repeat: repeatMode) ?? false }
    /// Whether previous is offered: whenever an item is current, since at the first it restarts.
    public var canGoPrevious: Bool { order?.current != nil }
    /// Whether source `key` of tune `tuneID`'s page is the item this queue is on.
    public func plays(_ key: QueueKey, ofTune tuneID: String) -> Bool {
        source == .tune(id: tuneID) && currentKey == key
    }
    /// The items after the current one, in play order, as Up Next lists them.
    public var upcomingKeys: [QueueKey] { order?.ahead ?? [] }
    /// The source's items that can play now. A queued item outside it is passed over at its turn.
    public private(set) var playableKeys: Set<QueueKey> = []
    /// How many items the source holds, the ones the queue passes over included.
    public private(set) var sourceCount = 0
    /// Whether the full player offers Up Next: while a list or tune page plays whose source
    /// holds more than one item, counting the ones the queue passes over.
    var offersUpNext: Bool { isActive && sourceCount > 1 }
    /// The playing list as the queue last read it in the attached store: nil until read, and
    /// `.some(nil)` once the list is gone. Up Next shows the list from this read.
    private(set) var followedList: ListContents??
    /// The entries of ``followedList`` by tune, built once for each read.
    private(set) var followedEntries: [String: ListEntry] = [:]
    /// Whether the queue's item plays, or is meant to while an item change is under way. It
    /// holds through an item change, so it does not flicker each turn.
    public var isPlayingOrStarting: Bool {
        guard player.queue === self else { return false }
        return isSettled ? player.transport?.isPlaying == true : playIntended
    }
    /// Whether the player holds the current item. False while an item resolves, when the player
    /// still holds the one being left.
    public var isSettled: Bool { loadedGeneration == generation }

    static let repeatKey = "listPlayback.repeat"
    static let shuffleKey = "listPlayback.shuffle"
    /// Seconds into an item past which previous restarts it rather than going back.
    nonisolated static let restartAfter: TimeInterval = 3

    /// The repeat a source plays with: a list's own, and none for a tune page.
    nonisolated static func playedRepeat(_ mode: RepeatMode, for source: QueueSource) -> RepeatMode {
        source.hasShuffleAndRepeat ? mode : .off
    }

    /// Off, then repeat the list, then repeat the tune, then off again. A tune page keeps
    /// repeat off.
    nonisolated static func cycledRepeat(_ mode: RepeatMode, for source: QueueSource?) -> RepeatMode {
        guard source?.hasShuffleAndRepeat != false else { return mode }
        return switch mode {
        case .off: .list
        case .list: .one
        case .one: .off
        }
    }

    /// Whether previous restarts the item at `position` rather than going back one: past
    /// ``restartAfter`` seconds, and always at the first item.
    nonisolated static func previousRestarts(elapsed: TimeInterval, position: Int) -> Bool {
        elapsed > restartAfter || position == 1
    }

    let player: PlayerModel
    private let commands: any TrackCommands
    private let defaults: UserDefaults
    private let analytics: AnalyticsClient
    @ObservationIgnored private var rng: any RandomNumberGenerator
    /// Observed, so ``nextKey`` follows a reshuffle that leaves the position as it was.
    private var order: PlayQueueOrder?
    /// Bumped by every turn and every change of course, so an answer that arrives after the
    /// queue has moved on is dropped.
    private var generation = 0
    /// Whether the musician means the queue to play: set by each turn, which plays its item,
    /// and by pause and resume. Read while an item change leaves the player's state unknown, and
    /// by the turn's load, so a pause during the change holds.
    private var playIntended = false
    /// The generation whose item the player holds. The player's reports count only while it is
    /// the current one, since until a new turn loads, they are about the item being left.
    private var loadedGeneration: Int?
    /// Items skipped in a row since one last played through or the musician moved.
    @ObservationIgnored private var skips = 0
    /// What started the turn under way. An item that cannot play passes it on to the next.
    @ObservationIgnored private var trigger = PlaybackTrigger.chosen
    /// How the turn under way's play follows the play it replaces.
    @ObservationIgnored private var playTransition = PlayTransition()
    /// The items that have loaded to play since the queue started, each once however often it
    /// played, which a list's end reports as the tunes it played.
    @ObservationIgnored private var playedKeys: Set<QueueKey> = []
    /// A list's start, reported once its first tune loads, so a list that never plays is never
    /// counted.
    @ObservationIgnored private var unreportedStart: AnalyticsEvent?
    /// The store the queue reads its items from and follows its source in, nil until one is
    /// attached.
    @ObservationIgnored private(set) var attachedStore: CrosstuneStore?
    /// Follows the playing source's edits in ``attachedStore``, restarted for each source.
    @ObservationIgnored private var following: Task<Void, Never>?

    public init(
        player: PlayerModel, commands: any TrackCommands, defaults: UserDefaults = .standard,
        rng: any RandomNumberGenerator = SystemRandomNumberGenerator(), analytics: AnalyticsClient = .noop
    ) {
        self.player = player
        self.commands = commands
        self.defaults = defaults
        self.analytics = analytics
        self.rng = rng
        listRepeat = defaults.string(forKey: Self.repeatKey).flatMap(RepeatMode.init(rawValue:)) ?? .off
        listShuffled = defaults.bool(forKey: Self.shuffleKey)
        player.onPlayedOutsideQueue = { [weak self] in self?.endMessage = nil }
    }

    /// Plays the tunes `report` says will play, so the bar counts the same tunes as the list, from
    /// `tuneID` when it is one of them. Whatever was loaded stops at once rather than playing on
    /// while the first tune resolves.
    public func startList(
        listID: String, name: String, report: PlaylistReport, shuffled: Bool, at tuneID: String? = nil
    ) {
        player.close(endingQueue: .replaced)
        startList(listID: listID, name: name, keys: report.playable, shuffled: shuffled, at: tuneID)
    }

    /// Plays the tunes `keys` of list `listID` from `tuneID`, or from the start or a random tune
    /// when nil, in place of any queue already playing.
    public func startList(listID: String, name: String, keys: [QueueKey], shuffled: Bool, at tuneID: String? = nil) {
        setShuffledDefault(shuffled)
        start(.list(id: listID), name: name, keys: keys, shuffled: shuffled, at: tuneID)
        unreportedStart = .playlistStarted(
            shuffle: shuffled, repeat: CrosstuneAnalytics.RepeatMode(listRepeat), count: count, listID: listID)
    }

    /// Plays the sources `keys` of tune `tuneID`, in the tune page's order, from `key` or the
    /// first, in place of any queue already playing. A tune page has no shuffle or repeat, and
    /// the list's choices for them stay as they were.
    public func startTune(tuneID: String, title: String, keys: [QueueKey], at key: QueueKey? = nil) {
        player.close(endingQueue: .replaced)
        start(.tune(id: tuneID), name: title, keys: keys, shuffled: false, at: key)
    }

    /// Plays tune `detail`'s page from `item`, as a play on the page does. A source the queue
    /// cannot play now plays on its own, with no queue. While the page's own queue plays, the
    /// queue moves to the source rather than starting again.
    func playTunePage(_ detail: TuneDetail, from item: PlayerItem) {
        let key = TuneSourceKey(item).key
        let sources = TunePageSources(detail, online: isOnline(), playing: player.playing)
        guard sources.playable.contains(key) else {
            player.play(item, origin: .tune(id: detail.tune.id), source: .tune)
            return
        }
        guard source == .tune(id: detail.tune.id) else {
            startTune(tuneID: detail.tune.id, title: detail.tune.title, keys: sources.playable, at: key)
            return
        }
        // A source with nothing to play now plays on its own, as a list row's does.
        Task {
            if await jump(to: key) { return }
            player.play(item, origin: .tune(id: detail.tune.id), source: .tune)
        }
    }

    /// Plays `keys` in place of any queue already playing.
    private func start(_ source: QueueSource, name: String, keys: [QueueKey], shuffled: Bool, at key: QueueKey?) {
        if isActive { reportEnd(.replaced) }
        playedKeys = []
        let order = PlayQueueOrder(keys: keys, shuffled: shuffled, startAt: key, using: &rng)
        self.order = order
        self.source = source
        sourceName = name
        count = order.count
        playableKeys = Set(keys)
        sourceCount = order.count
        title = nil
        skips = 0
        endMessage = nil
        unreportedStart = nil
        player.queue = self
        restartFollowing()
        commands.enable(
            nextAvailable: canGoNext, previousAvailable: canGoPrevious,
            next: { [weak self] in
                self?.player.activity.systemCommand()
                self?.next()
            },
            previous: { [weak self] in
                self?.player.activity.systemCommand()
                self?.previous()
            })
        playCurrent(.chosen, following: PlayTransition())
    }

    /// Takes the source's new order of `keys`, every item it holds, as after an edit or a sync.
    /// The item playing keeps playing; what plays next follows the new order. An added item
    /// joins only when it is in `playable`; one already queued stays and is passed over on its
    /// turn if it cannot play then.
    func follow(_ keys: [QueueKey], playable: Set<QueueKey>) {
        guard isActive, var order else { return }
        order.follow(keys, playable: playable, using: &rng)
        self.order = order
        count = order.count
        playableKeys = playable
        sourceCount = Set(keys).count
        if isSettled || title == nil { position = order.position }
        offerCommands()
    }

    /// Plays item `key` now. False when it is not in the queue or has nothing to play; the
    /// caller then ends the queue and plays the item on its own.
    public func jump(to key: QueueKey) async -> Bool {
        guard let source, var probe = order, probe.jump(to: key) else { return false }
        let restarts = order?.current == key
        let settled = isSettled
        let turn = advanceGeneration()
        playIntended = true
        guard let resolved = await resolve(source, key) else {
            // The item already playing still reports, unless something else moved meanwhile.
            if settled, turn == generation { loadedGeneration = turn }
            // A turn this jump replaced will not play, so the intent follows what the player does.
            if turn == generation { playIntended = player.transport?.isPlaying == true }
            return false
        }
        // Something else took over while the item resolved, and that wins.
        guard turn == generation, isActive, order?.jump(to: key) == true else { return true }
        skips = 0
        trigger = .chosen
        playTransition = PlayTransition(skipsPlayUnderWay: true, restartsPrevious: restarts)
        showCurrent()
        load(resolved, turn: turn)
        return true
    }

    /// Skips to the next item. At the end of a list with repeat off the list ends, paused on its
    /// last tune. A tune page's last source has no next, and plays on.
    public func next() {
        guard isActive, canGoNext || listID != nil else { return }
        skips = 0
        let left = order?.current
        guard order?.next(repeat: repeatMode, using: &rng) != nil else {
            // While the next item resolves, the player still holds the one being left.
            if player.queue === self { player.transport?.pause() }
            end(.finished)
            return
        }
        playCurrent(
            .skip, following: PlayTransition(skipsPlayUnderWay: true, restartsPrevious: order?.current == left))
    }

    /// Restarts the item once it has played past ``restartAfter`` seconds, and at the first item;
    /// otherwise goes back one item.
    public func previous() {
        guard isActive else { return }
        skips = 0
        if isSettled, let transport = player.transport,
            Self.previousRestarts(elapsed: transport.elapsed, position: position)
        {
            transport.seek(to: 0)
            player.activity.restartedByQueue()
            return
        }
        let left = order?.current
        _ = order?.previous()
        // Landing on the same item restarts it, a replay rather than a skip.
        let restarts = order?.current == left
        playCurrent(.previous, following: PlayTransition(skipsPlayUnderWay: !restarts, restartsPrevious: restarts))
    }

    /// Off, then repeat the list, then repeat the tune, then off again. Does nothing while a
    /// tune page plays.
    public func cycleRepeat() {
        guard source?.hasShuffleAndRepeat != false else { return }
        listRepeat = Self.cycledRepeat(listRepeat, for: source)
        defaults.set(listRepeat.rawValue, forKey: Self.repeatKey)
        offerCommands()
        if let source {
            analytics.send(
                .repeatChanged(repeat: CrosstuneAnalytics.RepeatMode(listRepeat), queue: source.analyticsQueue))
        }
    }

    /// Shuffles the tunes after the current one, or returns to list order from it. Does nothing
    /// while a tune page plays.
    public func setShuffled(_ on: Bool) {
        guard source?.hasShuffleAndRepeat != false else { return }
        setShuffledDefault(on)
        guard var order else { return }
        order.setShuffled(on, using: &rng)
        self.order = order
        if isSettled { position = order.position }
        offerCommands()
        if let source { analytics.send(.shuffleChanged(shuffle: on, queue: source.analyticsQueue)) }
    }

    /// Stops driving the player and leaves whatever it holds as it is. `reason` says why the
    /// queue ended.
    public func end(_ reason: QueueEnd) {
        reportEnd(reason)
        finish(message: nil)
    }

    /// Reports Up Next opening over the list or tune page playing. Does nothing while nothing
    /// plays.
    func reportUpNextOpened() {
        guard let source else { return }
        analytics.send(.upNextOpened(queue: source.analyticsQueue))
    }

    // MARK: Widget controls

    /// Pauses the queue's item as the Now Playing pause command does. Does nothing while the
    /// player holds something else.
    public func pause() async {
        guard player.queue === self else { return }
        playIntended = false
        player.transport?.pause()
    }

    /// Resumes the queue's item as the Now Playing play command does. Does nothing while the
    /// player holds something else. During an item change, the next item plays once it loads,
    /// rather than the one being left.
    public func resume() async {
        guard player.queue === self else { return }
        playIntended = true
        if isSettled { player.transport?.play() }
    }

    // MARK: PlayerQueue

    public func playerTrackEnded(_ end: TrackEnd) {
        guard isActive, isSettled else { return }
        // A track with no length never counts as played, so repeat cannot go round without end
        // when every other item fails.
        if end != .finished || (player.transport?.duration ?? 0) > 0 { skips = 0 }
        switch end {
        case .finished:
            let left = order?.current
            guard order?.afterFinish(repeat: repeatMode, using: &rng) != nil else {
                self.end(.finished)
                return
            }
            playCurrent(.autoAdvance, following: PlayTransition(restartsPrevious: order?.current == left))
        case .next:
            // MusicKit has already left the song, so a queue with no next ends there.
            if canGoNext {
                next()
            } else {
                self.end(.finished)
            }
        case .previous(let elapsed):
            // MusicKit has already moved off the song, so either way the item loads afresh. On
            // iOS MusicKit then plays the entry it moved to on its own, which would interrupt
            // whatever starts before it is done.
            let turn = advanceGeneration()
            Task { [weak self] in
                await self?.player.appleMusic?.player.settleAfterPrevious()
                guard let self, turn == generation, isActive else { return }
                // A restart is a replay, which ends the play under way as a stop rather than a skip.
                let left = order?.current
                if !Self.previousRestarts(elapsed: elapsed, position: position) { _ = order?.previous() }
                let restarts = order?.current == left
                playCurrent(
                    .previous, following: PlayTransition(skipsPlayUnderWay: !restarts, restartsPrevious: restarts))
            }
        }
    }

    public func playerCouldNotPlay(wasPaused: Bool) {
        guard isActive, isSettled else { return }
        // The player's own pause never reaches the intent, which the skip carries on.
        if wasPaused { playIntended = false }
        skip()
    }

    public func playerLeftQueue(_ reason: QueueEnd) {
        reportEnd(reason)
        clear(message: nil)
    }

    // MARK: Turns

    /// Resolves the current item and plays it as `trigger` started it, following the play under
    /// way as `transition` says, or skips it when it has nothing to play.
    private func playCurrent(_ trigger: PlaybackTrigger, following transition: PlayTransition) {
        guard let source, let key = order?.current else {
            end(.finished)
            return
        }
        self.trigger = trigger
        playTransition = transition
        playIntended = true
        showCurrent()
        let turn = advanceGeneration()
        Task { [weak self] in
            guard let self else { return }
            let resolved = await resolve(source, key)
            guard turn == generation, isActive else { return }
            guard let resolved else {
                skip()
                return
            }
            load(resolved, turn: turn)
        }
    }

    /// Loads paused when the musician paused while the item resolved.
    private func load(_ resolved: Turn, turn: Int) {
        loadedGeneration = turn
        title = resolved.title
        // The bar's title and subtitle change together, once the item is the one held.
        position = order?.position ?? 0
        count = order?.count ?? 0
        let origin: PlayOrigin =
            switch source {
            case .list(let id)?: .list(id: id)
            case .tune(let id)?: .tune(id: id)
            case nil: .dock
            }
        let nowPlaying = NowPlaying(title: resolved.title, tuneTitle: sourceName)
        // Refused while a recording is under way, or for a recording the plan holds back, either of
        // which the queue gives way to.
        guard
            player.playQueued(
                resolved.item, nowPlaying: nowPlaying, autoplay: playIntended, origin: origin, trigger: trigger,
                following: playTransition)
        else {
            end(.finished)
            return
        }
        if let key = order?.current { playedKeys.insert(key) }
        if let unreportedStart {
            analytics.send(unreportedStart)
            self.unreportedStart = nil
        }
    }

    /// Moves past an item that cannot play. Once every item has failed in a row, or the end of a
    /// queue that does not repeat is reached by failing, nothing left can play.
    private func skip() {
        skips += 1
        guard skips < count, order?.next(repeat: repeatMode, using: &rng) != nil else {
            reportEnd(.finished)
            finish(message: PlaybackQueueText.nothingLeft)
            return
        }
        // A skip continues the turn the musician started, so a pause made during it holds. The
        // item moved to is another, so it replays nothing.
        let intended = playIntended
        playCurrent(trigger, following: PlayTransition(skipsPlayUnderWay: playTransition.skipsPlayUnderWay))
        playIntended = intended
    }

    private func showCurrent() {
        currentKey = order?.current
        // With no item of the queue shown yet, the position leads; afterwards it waits for its
        // title, so the bar never names one item with another's place.
        if title == nil {
            position = order?.position ?? 0
            count = order?.count ?? 0
        }
        offerCommands()
    }

    /// Offers the system's next and previous only where they move the queue.
    private func offerCommands() {
        guard isActive else { return }
        commands.setAvailable(next: canGoNext, previous: canGoPrevious)
    }

    private func advanceGeneration() -> Int {
        generation += 1
        return generation
    }

    private func setShuffledDefault(_ on: Bool) {
        listShuffled = on
        defaults.set(on, forKey: Self.shuffleKey)
    }

    /// Reports a list's end for `reason`, with the tunes it played. A tune page is no list, and a
    /// list that never reported its start never played, so neither end reports anything.
    private func reportEnd(_ reason: QueueEnd) {
        guard let listID, !playedKeys.isEmpty else { return }
        analytics.send(.playlistEnded(endedBy: reason, count: playedKeys.count, listID: listID))
    }

    /// Lets go of the player and clears the queue. With a message, playback stops, since what
    /// the player holds is an item the queue has already left.
    private func finish(message: String?) {
        if player.queue === self { player.leaveQueue() }
        if message != nil { player.close() }
        clear(message: message)
    }

    private func clear(message: String?) {
        following?.cancel()
        following = nil
        showFollowedList(nil)
        generation += 1
        loadedGeneration = nil
        commands.disable()
        order = nil
        playableKeys = []
        sourceCount = 0
        source = nil
        sourceName = nil
        currentKey = nil
        playIntended = false
        title = nil
        position = 0
        count = 0
        skips = 0
        playedKeys = []
        unreportedStart = nil
        endMessage = message
    }
}

extension PlaybackQueue {
    private struct WeakQueue {
        weak var queue: PlaybackQueue?
    }

    /// Reads each item from `store` when its turn comes, within what this device can play and
    /// with the settings' play-first choice, and follows the playing source there, so its edits
    /// change what plays next. Call for each store, where the queue is made: every window shares
    /// the one queue. `online` says whether this device can reach the network now. Call
    /// ``detach()`` when the store goes away.
    public func attach(to store: CrosstuneStore, online: @escaping @MainActor () -> Bool) {
        let settings = settingsID(clerkUserID: store.userID)
        let choice = LiveQuery(store, initial: nil) { db in
            CrosstuneCommands.storedPlayFirst(try UserSettings.fetchOne(db, key: settings))
        }
        attachedStore = store
        isOnline = online
        resolve = Self.resolver(
            store: store, online: online,
            playFirst: { choice.value ?? UserSettings.defaultPlayFirst },
            playsFullSongs: { [player] in player.playsFullAppleMusicSongs },
            playing: { [player] in player.playing })
        restartFollowing()
    }

    /// Lets go of the attached store, so a store being closed or deleted has no reader left. The
    /// queue plays nothing until ``attach(to:online:)`` runs again. Call after the queue has
    /// ended, when the signed-in store goes away.
    public func detach() {
        following?.cancel()
        following = nil
        attachedStore = nil
        isOnline = { true }
        resolve = { _, _ in nil }
    }

    /// Follows the playing source in the attached store from now on, in place of any earlier
    /// source's follow.
    private func restartFollowing() {
        following?.cancel()
        following = nil
        showFollowedList(nil)
        guard let attachedStore, source != nil else { return }
        following = Task { [weak self] in
            await Self.followSource(of: WeakQueue(queue: self), in: attachedStore)
        }
    }

    /// Keeps `read` as the playing list's latest read, nil until the list is read.
    private func showFollowedList(_ read: ListContents??) {
        followedList = read
        followedEntries = Dictionary(
            (read??.entries ?? []).map { ($0.tune.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Follows the playing source in `store`, so an edit or a sync of a list or a tune page
    /// changes what plays next. Runs until the calling task is cancelled; the caller restarts it
    /// for each new source.
    func followSource(in store: CrosstuneStore) async {
        await Self.followSource(of: WeakQueue(queue: self), in: store)
    }

    /// Holds the queue weakly while waiting for the next change, so a queue nobody else holds is
    /// freed instead of kept alive by its own follow.
    private static func followSource(of weakQueue: WeakQueue, in store: CrosstuneStore) async {
        guard let followed = weakQueue.queue?.source else { return }
        let settings = settingsID(clerkUserID: store.userID)
        do {
            switch followed {
            case .list(let listID):
                let snapshots = ValueObservation.tracking { db in
                    try ListsPlayability.Snapshot.fetch(db, listID: listID, settingsID: settings)
                }
                .removeDuplicates()
                .values(in: store.database)
                for try await snapshot in snapshots {
                    guard let queue = weakQueue.queue else { return }
                    // A list that is gone leaves the queue to pass over each tune as it comes.
                    guard let contents = snapshot.lists.first else {
                        if queue.source == followed { queue.showFollowedList(.some(nil)) }
                        continue
                    }
                    guard queue.source == followed else { return }
                    queue.showFollowedList(contents)
                    let report = ListsPlayability.reports(
                        snapshot, canStart: true, playsFullSongs: queue.player.playsFullAppleMusicSongs,
                        online: queue.isOnline(), playing: queue.player.playing)[listID]
                    queue.follow(
                        contents.entries.shown(showArchived: snapshot.showArchived).map(\.tune.id),
                        playable: Set(report?.playable ?? []))
                }
            case .tune(let tuneID):
                let details = ValueObservation.tracking { db in
                    try TuneDetail.fetch(db, tuneID: tuneID, settingsID: settings)
                }
                .removeDuplicates()
                .values(in: store.database)
                for try await detail in details {
                    guard let queue = weakQueue.queue, queue.source == followed else { return }
                    // A tune that is gone leaves the queue to pass over each source as it comes.
                    guard let detail else { continue }
                    let sources = TunePageSources(detail, online: queue.isOnline(), playing: queue.player.playing)
                    queue.follow(sources.keys, playable: Set(sources.playable))
                }
            }
        } catch is CancellationError {
        } catch {
            Self.logger.error("The playing queue stopped following its source: \(error, privacy: .public)")
        }
    }
}
