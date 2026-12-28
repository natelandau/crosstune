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

    /// A playlist that was read in part can show its tunes with no connection.
    var canReadPlaylist: Bool {
        switch playlistLink(in: playlist) {
        case .appleMusic, .tidal:
            connectionNote == nil || (playlistRead?.link == playlistAddress && playlistRead?.tunes.isEmpty == false)
        case .spotify, nil: false
        }
    }

    /// Reads the playlist and opens its review. The same link as the last time opens the review that
    /// Back left, and one whose read stopped goes on from there.
    func continueFromLink() async {
        let link = playlistAddress
        guard !history.isNext(from: .playlist(link)) else { return await goForward() }
        replaceImport { model in
            if model.playlistRead?.link != link { model.playlistRead = PlaylistRead(link: link) }
            model.openReading(of: .playlist)
            let page = model.pageChanges
            Task { await model.readPlaylist(for: page) }
        }
    }

    /// Goes on with a read that stopped, from the part that it reached.
    func retryPlaylist() {
        guard playlistStopNote != nil, !isReading, !confirmsDiscard else { return }
        playlistStopNote = nil
        let page = pageChanges
        Task { await readPlaylist(for: page) }
    }

    private func readPlaylist(for page: Int) async {
        guard page == pageChanges else { return }
        while let playlist = playlistRead, !playlist.isComplete {
            // The account can change between two parts.
            guard let service = importService() else {
                playlistStopNote = playlistStopMessage(ImportFailure.notConfigured)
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
        guard let opening = await readOpening(for: startReading()), let playlist = playlistRead,
            let service = playlistLink(in: playlist.link)
        else { return }
        playlistRead = nil
        openReview(
            makeReview(
                of: ListRead(tunes: playlist.tunes, lineCount: 0), by: .playlist,
                unreadCount: playlist.goesOnPastLimit ? 1 : 0,
                playlist: ReviewedPlaylist(service: service, name: playlist.name), opening: opening),
            from: .playlist(playlist.link))
    }

    private func playlistReadStopped(_ error: any Error) {
        logFailure(error)
        reportReadFailure(ImportReadFailure(error))
        guard error as? ImportFailure != .privatePlaylist else {
            // The person can only change the link, or share the playlist and read it from its start.
            playlistRead = nil
            changePage { $0.goBack() }
            failure = ImportCopy.privatePlaylist
            return
        }
        playlistStopNote = playlistStopMessage(error)
    }

    /// What the page says over Try Again, for every reason that a playlist stops before its end.
    private func playlistStopMessage(_ error: any Error) -> String {
        // With tunes read, that some are missing matters more than the reason.
        guard playlistRead?.tunes.isEmpty != false else { return ImportCopy.playlistPartlyRead }
        return switch error as? ImportFailure {
        case .offline: ImportCopy.offline
        case .notConfigured: ImportCopy.photosAndLinksUnavailable
        case .timedOut: ImportCopy.musicServiceTimedOut
        default: failureMessage(error)
        }
    }
}
