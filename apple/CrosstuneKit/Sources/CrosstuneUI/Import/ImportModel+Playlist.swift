import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneSync
import Foundation

/// How a playlist is read, one part after the other. A part is never shown as the whole playlist.
extension ImportModel {
    /// The link as it is sent.
    var playlistAddress: String { playlist.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Why the playlist cannot be read now. Nil when it can, and while there is no text.
    var playlistNote: String? {
        let link = playlistLink(in: playlist)
        if link == .spotify { return ImportCopy.spotifyComingSoon }
        if let connectionNote { return connectionNote }
        return link == nil && !playlistAddress.isEmpty ? ImportCopy.pastePlaylistLink : nil
    }

    /// ``playlistNote``, for a screen reader to say as it comes. Nil for the one that only says what
    /// to type, which comes with the first letter.
    var spokenPlaylistNote: String? { playlistNote == ImportCopy.pastePlaylistLink ? nil : playlistNote }

    /// A playlist that was read in part can show its tunes with no connection.
    var canReadPlaylist: Bool {
        switch playlistLink(in: playlist) {
        case .appleMusic, .tidal:
            connectionNote == nil || (playlistRead?.link == playlistAddress && playlistRead?.tunes.isEmpty == false)
        case .spotify, nil: false
        }
    }

    /// Reports a try to go on with a text that is no link to a playlist. ``playlistNote`` says so on the
    /// page already.
    func reportRefusedPlaylist() {
        guard playlistNote == ImportCopy.pastePlaylistLink else { return }
        reportReadFailure(.other)
    }

    /// Reads the playlist and opens its review. The same link as the last time opens the review that
    /// Back left, and one whose read stopped goes on from there.
    func continueFromLink() async {
        let link = playlistAddress
        guard !history.isNext(from: .playlist(link)) else { return await goForward() }
        guard !history.isNext(from: .partOfPlaylist(link)) else {
            return showStoppedPlaylist { $0.openBeforeNext(.reading) }
        }
        replaceImport { model in
            if model.playlistRead?.link != link { model.playlistRead = PlaylistRead(link: link) }
            model.openReading(of: .playlist)
            let page = model.pageChanges
            Task { await model.readPlaylist(for: page) }
        }
    }

    /// Goes on with a read that stopped, from the part that it reached. The review of the part before is
    /// let go, after a question when the person changed it.
    func retryPlaylist() {
        guard playlistStopNote != nil, !isReading, !confirmsDiscard else { return }
        replaceImport { model in
            // Only from the page of the link does a new page take the place of the ones ahead.
            model.changePage { history in
                history.goBack()
                history.open(.reading)
            }
            let page = model.pageChanges
            Task { await model.readPlaylist(for: page) }
        }
    }

    /// How many tunes a playlist gave before its read stopped. Nil when the person cannot go on with them.
    var tunesOfStoppedPlaylist: Int? {
        guard playlistStopNote != nil, let count = playlistRead?.tunes.count, count > 0 else { return nil }
        return count
    }

    /// Opens the review of the tunes that were read before the playlist stopped. The review that Back
    /// left stays, with the person's changes.
    func continueWithPartOfPlaylist() async {
        guard tunesOfStoppedPlaylist != nil, let link = playlistRead?.link, !isReading, !confirmsDiscard
        else { return }
        guard !history.isNext(from: .partOfPlaylist(link)) else { return await goForward() }
        await openPlaylistReview()
    }

    /// Whether the review is of a playlist that stopped, so Back leads to where the person can read on.
    var reviewsPartOfPlaylist: Bool {
        guard page == .review, let link = playlistRead?.link else { return false }
        return history.currentBasis == .partOfPlaylist(link)
    }

    /// Shows the page of a playlist that stopped again, with the review of its part ahead.
    func showStoppedPlaylist(_ change: (inout ImportPageHistory) -> Void) {
        showReading(of: .playlist, change)
        playlistStopNote = ImportCopy.playlistPartlyRead
    }

    private func readPlaylist(for page: Int) async {
        guard page == pageChanges else { return }
        while let playlist = playlistRead, !playlist.isComplete {
            // The account can change between two parts.
            guard let service = importService() else {
                playlistStopNote = playlistStopMessage(nil)
                reportReadFailure(.other)
                return
            }
            let result = await read(for: startReading()) {
                try await service.playlist(playlist.link, position: playlist.nextPosition)
            }
            switch result {
            case nil: return
            case .failure(let error): return playlistReadStopped(error)
            case .success(let part):
                do {
                    try playlistRead?.add(part)
                } catch {
                    return playlistReadStopped(error)
                }
            }
        }
        await openPlaylistReview()
    }

    /// Opens the review of what was read. A part stays, so that its read can go on.
    private func openPlaylistReview() async {
        guard let opening = await readOpening(for: startReading()), let playlist = playlistRead,
            let service = playlistLink(in: playlist.link)
        else { return }
        if playlist.isComplete { playlistRead = nil }
        openReview(
            makeReview(
                of: ListRead(tunes: playlist.tunes, lineCount: 0), by: .playlist,
                unreadCount: playlist.goesOnPastLimit ? 1 : 0,
                playlist: ReviewedPlaylist(service: service, name: playlist.name), opening: opening),
            from: playlist.isComplete ? .playlist(playlist.link) : .partOfPlaylist(playlist.link))
    }

    private func playlistReadStopped(_ error: any Error) {
        logFailure(error)
        reportReadFailure(readFailure(error))
        let failure = error as? ImportFailure
        // Tunes that were read stay in reach, also when the playlist became private since.
        guard failure != .privatePlaylist || playlistRead?.tunes.isEmpty == false else {
            // The person can only change the link, or share the playlist and read it from its start.
            playlistRead = nil
            changePage { $0.goBack() }
            self.failure = ImportCopy.privatePlaylist
            return
        }
        playlistStopNote = playlistStopMessage(failure ?? .other)
    }

    /// What the page says over Try Again, for every reason that a playlist stops before its end. Nil says
    /// that nothing can be read through the API now.
    private func playlistStopMessage(_ failure: ImportFailure?) -> String {
        // With tunes read, that some are missing matters more than the reason.
        guard playlistRead?.tunes.isEmpty != false else { return ImportCopy.playlistPartlyRead }
        return switch failure {
        case nil: ImportCopy.photosAndLinksUnavailable
        case .offline: ImportCopy.offline
        case .notConfigured: ImportCopy.playlistsUnavailable
        case .timedOut, .noResponse(isTimeout: true): ImportCopy.musicServiceTimedOut
        default: ImportCopy.playlistNotRead
        }
    }
}
