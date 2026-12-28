import CrosstuneCommands
import CrosstuneVocabulary
import Foundation

/// The import sheet's words, the same on every client.
public enum ImportCopy {
    public static let title = "Import Tunes"

    public static let photos = "Photos"
    public static let googleSheets = "Google Sheets"
    public static let paste = "Paste"
    public static let playlistLink = "Playlist Link"
    public static let file = "File"
    public static let chooseATab = "Choose a Tab"
    public static let columns = "Columns"
    public static let review = "Review"

    public static let sourceIntro =
        "Start with any list you keep. You can import as many as you like, and check everything before it is added."
    public static let takePhoto = "Take Photo"
    public static let takePhotoDetail = "A handwritten or printed list"
    public static let choosePhotos = "Choose Photos"
    public static let choosePhotosDetail = "Pictures or screenshots of lists or notes"
    public static let photosDetail = "Pictures of a handwritten or printed list, or screenshots of notes"
    public static let googleSheetsDetail = "Sign in to Google and choose a sheet"
    public static let pasteDetail = "A list, spreadsheet cells, or links"
    public static let pasteDetailLarge = "A list, spreadsheet cells, or links to tracks"
    public static let playlistLinkDetail = "Apple Music or TIDAL\nSpotify is coming soon"
    public static let playlistLinkDetailLarge = "Apple Music or TIDAL. Spotify is coming soon."
    public static let chooseFile = "Choose File"
    public static let fileDetail = "Excel, CSV, or text"
    public static let dropNote = "You can also drop photos or a file anywhere in this window."
    public static let offline =
        "You're offline. Photos, Google Sheets, and playlist links need a connection. Paste and files still work, but may need more fixes."
    public static let photosUnavailable =
        "Reading photos isn't available right now. Try again later, or paste your list."

    public static let discardTitle = "Discard this import?"
    public static let discardMessage = "The tunes in this import will not be added to your catalog."

    public static let pasteLabel = "Your Tunes"
    public static let pastePlaceholder = "Paste your tunes, one per line"
    public static let chooseFileButton = "Choose File…"
    public static let continueAction = "Continue"
    @MainActor public static var back: String { FindRecordingsSheet.back }

    public static let oneFileOnly = "Crosstune can import one file at a time."
    public static let pasteTooLarge = "This text is too long to import. Paste a smaller part of it, then try again."
    public static let textFileTooLarge =
        "This file has too much in it to import. Split it into smaller files, then try again."

    public static let statusLabel = TuneFieldLabels.status
    public static let listLabel = "Add These to a List"
    public static let noList = "Don't Add"
    public static let newList = "New List"
    @MainActor public static var listNameLabel: String { ListNameSheet.nameLabel }

    public static let noTunesFound = "No tunes found."
    public static let alreadyInCatalog = "Already in your catalog"
    public static let shortenedNote = "Shortened to \(Vocabulary.Limits.Tune.title) characters"
    public static let overLimitNote =
        "Only the first \(importTuneLimit) tunes are shown. Import the rest separately."

    public static let importAnotherList = "Import Another List"
    public static let importAnotherNote =
        "Keep tunes somewhere else too? Import another list. Crosstune asks before it merges tunes with the same name."

    public static let whatCanIPaste = "What can I paste?"
    public static let helpWithImporting = "Help with importing"
    public static let helpURL = URL(string: "https://crosstune.app/help/import")!

    /// Why a file of a kind that no source reads is refused.
    public static func unknownFileKind(fileExtension: String?) -> String {
        let kind = fileExtension.map { ".\($0) files" } ?? "this kind of file"
        return
            "Crosstune can't import \(kind). It can import photos, Excel (.xlsx), CSV (.csv), and text (.txt) files."
    }

    public static func fileTooLarge(maximumBytes: Int) -> String {
        "This file is too large to import. The maximum size is \(ByteText.bytes(Int64(maximumBytes)))."
    }

    /// The check button's name, which carries the row's title for a screen reader.
    public static func include(_ title: String) -> String {
        "Include \(title)"
    }

    public static func addTunes(_ n: Int) -> String {
        "Add \(CatalogSearch.tunesTitleCase(n))"
    }

    public static func tunesAdded(_ n: Int) -> String {
        "\(CatalogSearch.tunes(n)) added"
    }

    public static func notImported(_ values: [String]) -> String {
        "Not imported: \(values.joined(separator: ", "))"
    }

    /// Says that Add turns the instruments on in Settings.
    public static func turnsOn(_ instruments: [String]) -> String {
        let names = instruments.enumerated().map { index, instrument in
            let label = Vocabulary.instrumentLabels[instrument] ?? instrument
            return index == 0 ? label : label.lowercased()
        }
        let list = names.formatted(.list(type: .and).locale(Locale(identifier: "en")))
        return "\(list) will also be on in Settings, so your tunes show these tunings."
    }

    /// The default name of a list made by an import: "Imported" and the local date.
    public static func listName(on date: Date, calendar: Calendar = .current) -> String {
        "Imported \(CalendarDay.day(date, calendar: calendar))"
    }
}

extension ImportPage {
    /// What the page is called.
    public var title: String {
        switch self {
        case .source, .reading, .done: ImportCopy.title
        case .permission(.photos), .photos: ImportCopy.photos
        case .permission(.text), .paste: ImportCopy.paste
        case .link: ImportCopy.playlistLink
        case .sheets: ImportCopy.googleSheets
        case .file: ImportCopy.file
        case .tab: ImportCopy.chooseATab
        case .columns: ImportCopy.columns
        case .review: ImportCopy.review
        }
    }
}
