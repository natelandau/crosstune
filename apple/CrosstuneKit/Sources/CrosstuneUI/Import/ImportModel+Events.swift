import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneSync

/// What an import reports about its source and its reads. Nothing that the person gave is in it.
extension ImportModel {
    /// Remembers where the tunes come from, and reports it when it is another source than the last one of
    /// this import. Call it before the source's page opens, and only once nothing keeps it from opening.
    func chooseSource(_ source: ImportSourceKind) {
        guard chosenSource != source || isDone else { return }
        chosenSource = source
        analytics.send(.importSourceChosen(source: source))
    }

    /// Reports a read that failed in front of the person, once for each reason of one read. A read that
    /// they left is not reported.
    /// `source` is for a source whose page did not open, so it is not the chosen one.
    func reportReadFailure(_ reason: ImportReadFailure, of source: ImportSourceKind? = nil) {
        guard let source = source ?? chosenSource else { return }
        analytics.send(.importReadFailed(source: source, reason: reason))
    }

    /// What is reported for an error that a read has just thrown.
    func readFailure(_ error: any Error) -> ImportReadFailure {
        ImportReadFailure(error, isOffline: isOfflineNow())
    }

    /// Shows and reports why the source could not be read.
    func readFailed(_ error: any Error) {
        report(error)
        reportReadFailure(readFailure(error))
    }

    /// Shows and reports why the file picker gave no file.
    func filePickerFailed(_ error: any Error) {
        report(error)
        reportReadFailure(.unreadableFile, of: .file)
    }
}

extension ImportSource {
    var kind: ImportSourceKind {
        switch self {
        case .photos: .photo
        case .googleSheets: .googleSheets
        case .paste: .paste
        case .playlistLink: .playlist
        case .file: .file
        }
    }
}

extension ImportPage.Permission {
    var readingKind: AIReadingKind {
        switch self {
        case .photos: .photos
        case .text, .textFile: .text
        }
    }
}

extension ListRead {
    /// What gave these tunes, for a list that the device read. Ask before the links are looked up.
    var reader: ImportReader {
        !tunes.isEmpty && tunes.allSatisfy { $0.title.isEmpty && !$0.links.isEmpty } ? .links : .plain
    }
}

extension ImportReadFailure {
    /// `isOffline` says whether the device has no network now, since a lost network can fail a request in
    /// other ways first.
    init(_ error: any Error, isOffline: Bool = false) {
        self =
            switch error {
            case ImportFailure.unreadable where isOffline, GoogleSheetsError.other where isOffline,
                GoogleSheetsError.timedOut where isOffline:
                .offline
            case ImportFailure.offline, GoogleSheetsError.offline: .offline
            case ImportFailure.refused, GoogleSheetsError.refused: .refused
            case ImportFailure.timedOut, ImportFailure.noResponse(isTimeout: true), GoogleSheetsError.timedOut:
                .timedOut
            case ImportFailure.notConfigured: .notConfigured
            case ImportFailure.freeLimit: .freeLimit
            case ImportFailure.dailyLimit: .dailyLimit
            case ImportFailure.monthlyLimit: .monthlyLimit
            case ImportFailure.privatePlaylist: .privatePlaylist
            case is ImportFile.ReadError, is ImportTextError, GoogleSheetsError.tooLarge: .unreadableFile
            default: .other
            }
    }

    /// Nil when the person's own answer stopped the photos.
    init?(_ stop: PhotoPages.Stop) {
        switch stop {
        case .notAllowed: return nil
        case .noService: self = .other
        case .failure(let failure): self.init(failure)
        }
    }
}
