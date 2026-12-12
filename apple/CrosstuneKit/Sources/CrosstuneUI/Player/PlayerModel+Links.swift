import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneStore
import Foundation
import Observation

/// Opening links in their provider, and deciding how a loaded link plays: through MusicKit or
/// in its embed, within a deadline.
extension PlayerModel {
    /// Opens the loaded link in its provider's own app or site with `open`, and reports and
    /// records it.
    public func openLinkInProvider(with open: (URL) -> Void) {
        guard let item, let link = item.link, let url = link.providerURL else { return }
        analytics.linkOpened(provider: link.provider, linkID: item.id)
        activity.linkOpenedExternally(item.id, service: link.provider)
        open(url)
    }

    /// The loaded link's embed sent the musician on to `url`, reported and recorded only when it
    /// is the link's provider rather than a page such as a consent or sign-in prompt.
    public func embedOpened(_ url: URL) {
        guard let item, let link = item.link, Self.isProviderSite(url, provider: link.provider) else { return }
        analytics.linkOpened(provider: link.provider, linkID: item.id)
        activity.linkOpenedExternally(item.id, service: link.provider)
    }

    /// Records `link`, which the player does not hold, as a play opened in its own app or site
    /// from `origin`.
    func linkOpenedOutside(_ link: RecordingLink, origin: PlayOrigin) {
        activity.linkOpenedExternally(link.id, service: link.provider, origin: origin)
    }

    /// The domains each embedding provider's own pages live under. Wider than the hosts a pasted
    /// link is recognized by, since an embed links out to pages such as geo.music.apple.com.
    static let providerDomains: [String: [String]] = [
        "youtube": ["youtube.com", "youtu.be"],
        "spotify": ["spotify.com"],
        "apple_music": ["music.apple.com"],
        "tidal": ["tidal.com"],
        "soundcloud": ["soundcloud.com"],
        "bandcamp": ["bandcamp.com"],
        "internet_archive": ["archive.org"],
        "slippery_hill": ["slippery-hill.com"],
    ]

    static func isProviderSite(_ url: URL, provider: String) -> Bool {
        guard let host = url.host()?.lowercased(), let domains = providerDomains[provider] else { return false }
        return domains.contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    /// Stops the loaded link's embed, or plays it again after a stop: the play button of a link
    /// in its embed.
    public func toggleEmbed() {
        isEmbedStopped ? playStoppedEmbed() : stopEmbed()
    }

    /// Answers a press on the loaded item's own row or button: plays a link stopped in its embed
    /// again in place, as the bar's Play does, so a queue keeps its place; otherwise closes the
    /// player.
    public func closeOrPlayStoppedEmbed() {
        isEmbedStopped ? playStoppedEmbed() : close()
    }

    /// Unloads the loaded link's embed, so its sound stops, keeping the link, the player, and a
    /// queue's place. Its play ends as a pause ends it.
    func stopEmbed() {
        guard playsInEmbed, !isEmbedStopped else { return }
        isEmbedStopped = true
        activity.untimedLinkStopped()
    }

    /// Loads the stopped embed again, which its provider starts from the beginning as a new play.
    /// Refused while a recording is being recorded, when nothing may play.
    func playStoppedEmbed() {
        guard playsInEmbed, isEmbedStopped, !isCapturing() else { return }
        isEmbedStopped = false
        activity.untimedLinkStarted()
    }

    /// Plays a just-loaded link: through MusicKit when it can, otherwise in its embed, in full.
    /// `autoplay` false leaves a MusicKit track paused at its start, and `embedPlays` false loads
    /// the embed stopped. `asksAccess` false plays the embed rather than show the access
    /// prompt, and `expandsOnFallBack` false leaves the player as it is shown when the embed plays
    /// instead. `startsPlay` false, for a link reloaded in place, records no play when the embed
    /// shows.
    func startLink(
        _ item: PlayerItem, autoplay: Bool = true, embedPlays: Bool, asksAccess: Bool = true,
        expandsOnFallBack: Bool = true, startsPlay: Bool = true
    ) {
        guard let kind = item.link?.appleMusic, let appleMusic else {
            showEmbed(playing: embedPlays, startsPlay: startsPlay)
            isExpanded = item.link != nil
            return
        }
        let expands = expandsOnFallBack
        decide(
            item, kind: kind, appleMusic: appleMusic, queued: false, autoplay: autoplay, asksAccess: asksAccess
        ) { [weak self] emptyingQueue in
            self?.fallBack(
                emptyingQueue: emptyingQueue, expanding: expands, playing: embedPlays, startsPlay: startsPlay)
        }
    }

    /// Finds, loads, and starts the Apple Music song `kind` for the link `item` through MusicKit,
    /// handing every outcome that cannot play it to `fail`, which takes whether the load left a
    /// queue to empty. `queued` plays it guarded, yielding the audio session first and never
    /// prompting for access; `autoplay` false leaves it paused at its start.
    func decide(
        _ item: PlayerItem, kind: AppleMusicItem, appleMusic: AppleMusic, queued: Bool, autoplay: Bool,
        asksAccess: Bool, fail: @escaping @MainActor (_ emptyingQueue: Bool) -> Void
    ) {
        linkAudio = .deciding
        holdsAutoplay = false
        if !queued { isExpanded = false }
        let id = item.id
        startDeadline(id) { fail(true) }
        deciding = Task { [weak self] in
            var access = await appleMusic.access.current()
            guard let self, isDeciding(id) else { return }
            if access == .notAsked && asksAccess {
                deadline?.cancel()
                analytics.appleMusicAnswered(await appleMusic.access.request())
                guard isDeciding(id) else { return }
                startDeadline(id) { fail(true) }
                // Read again under the deadline: the subscription lookup needs the network.
                access = await appleMusic.access.current()
                guard isDeciding(id) else { return }
            }
            noteFullTracks(access == .fullTracks)
            guard access == .fullTracks else {
                fail(false)
                return
            }
            // Checked here as well as after the load: yielding would switch the session of a
            // take that started while access was looked up.
            guard !isCapturing() else {
                close(endingQueue: .replaced)
                return
            }
            if queued { audio.yieldSessionToMusic() }
            var started = false
            defer { if queued && !started { playbackDidNotStart() } }
            guard await appleMusic.player.load(kind, guarded: queued), isDeciding(id) else {
                guard isDeciding(id) else { return }
                fail(true)
                return
            }
            guard !isCapturing() else {
                // A queue left behind would answer the headphones' play button during the recording.
                close(endingQueue: .replaced)
                return
            }
            // The queue left while the song loaded, so nothing watches this guard queue to play it.
            let abandoned = queued && queue == nil
            if autoplay && !abandoned && !holdsAutoplay {
                guard await appleMusic.player.start(), isDeciding(id) else {
                    guard isDeciding(id) else {
                        // A start that lands after the deadline or a close would play under the
                        // embed, or with no player shown, unless another link now owns MusicKit.
                        if linkAudio != .native && linkAudio != .deciding { appleMusic.player.stop() }
                        return
                    }
                    fail(true)
                    return
                }
                started = true
            }
            finishDeciding()
            linkAudio = .native
            loadedGuarded = queued
            // The queue may have left while the song loaded.
            releaseGuard()
        }
    }

    /// Whether the decision for link `id` still holds: not cancelled, and the link still loaded.
    func isDeciding(_ id: String) -> Bool {
        !Task.isCancelled && holds(.link, id: id) && linkAudio == .deciding
    }

    /// Runs `onTimeout` if link `id` is still being decided once the decision timeout passes.
    func startDeadline(_ id: String, onTimeout: @escaping @MainActor () -> Void) {
        deadline?.cancel()
        let timeout = decisionTimeout
        let sleep = sleep
        deadline = Task { [weak self] in
            try? await sleep(timeout)
            guard let self, isDeciding(id) else { return }
            onTimeout()
        }
    }

    /// Plays a queued Apple Music song through MusicKit, guarded so its own next and previous
    /// report to the queue. Never asks for access. A link that cannot play that way plays in
    /// its embed, stopped when `autoplay` is false.
    func startQueuedSong(_ item: PlayerItem, autoplay: Bool = true) {
        guard case .song? = item.link?.appleMusic, let kind = item.link?.appleMusic, let appleMusic else {
            fallBack(emptyingQueue: false, expanding: true, playing: autoplay)
            return
        }
        decide(item, kind: kind, appleMusic: appleMusic, queued: true, autoplay: autoplay, asksAccess: false) {
            [weak self] emptyingQueue in
            guard let self else { return }
            // Shown in full only for the queue; one that left mid-decision leaves a single song.
            fallBack(emptyingQueue: emptyingQueue, expanding: queue != nil, playing: autoplay)
        }
    }

    /// Lets go of a loaded item whose row is gone or that the plan stops: a queue moves on to its
    /// next track, and otherwise the player closes.
    func dropGoneItem() {
        if queuedNowPlaying != nil {
            queuedItemCannotPlay(wasPaused: isLoadedPaused)
        } else {
            close()
        }
    }

    /// Whether the loaded item is ready and paused, or a link's embed is stopped. One still
    /// loading or being decided is not.
    var isLoadedPaused: Bool {
        isEmbedStopped || (recordingAudio == .loaded || linkAudio == .native) && transport?.isPlaying != true
    }

    /// Closes the queued item, which cannot play here, and tells the queue. The queue stays
    /// attached, with its session held, for the track it picks next, which the player shows as
    /// it was: in full or not. `wasPaused` is for an item that had loaded; one that failed to load
    /// was never paused.
    func queuedItemCannotPlay(wasPaused: Bool = false) {
        unloadItem(keepsExpansion: queue != nil)
        queue?.playerCouldNotPlay(wasPaused: wasPaused)
    }

    /// Ends the decision with the link's embed, in full unless `expanding` is false, and stopped
    /// unless `playing`. `emptyingQueue` clears whatever a load left in the MusicKit queue; a
    /// decision that never loaded has nothing to clear. `startsPlay` records the embed as the start
    /// of a play, since an embed reports no start of its own.
    func fallBack(emptyingQueue: Bool, expanding: Bool, playing: Bool, startsPlay: Bool = true) {
        finishDeciding()
        if emptyingQueue { appleMusic?.player.stop() }
        showEmbed(playing: playing, startsPlay: startsPlay)
        guard expanding else { return }
        expandedWindow = nil
        isExpanded = true
    }

    /// Plays the loaded link in its embed, or loads it stopped for Play to start. Only an embed
    /// that plays starts a play, and only when `startsPlay`.
    private func showEmbed(playing: Bool, startsPlay: Bool) {
        linkAudio = .embed
        isEmbedStopped = !playing
        if playing && startsPlay { activity.untimedLinkStarted() }
    }

    func finishDeciding() {
        deciding?.cancel()
        deciding = nil
        deadline?.cancel()
        deadline = nil
    }
}
