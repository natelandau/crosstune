import CrosstuneCommands
import CrosstuneSync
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
    public static let photosAndLinksUnavailable =
        "Photos and playlist links are not available right now. Try again later, or paste your list."

    static let getPremium = "Get Premium"

    /// Why no photo can be read now. Nil for a reason that is about one photo alone.
    static func limitOnPhotos(_ failure: ImportFailure, allowance: ReadAllowance?) -> String? {
        switch failure {
        case .freeLimit:
            allowance?.limit.map {
                "You have used your \(freeReads($0)). You can still paste a list, or get Premium to read more photos."
            } ?? photosUnavailable
        case .dailyLimit:
            "You've reached today's limit for reading photos. Try again tomorrow, or paste your list."
        case .monthlyLimit:
            allowance?.monthResetsOn.map {
                "You've reached this month's limit for reading photos. You can read more from \(dayInUTC($0)), or paste your list."
            } ?? photosUnavailable
        case .notConfigured: photosUnavailable
        case .offline, .notAllowed, .refused, .unreadable, .noResponse, .timedOut, .privatePlaylist, .other: nil
        }
    }

    /// The API starts a month at midnight UTC, which is another day in most places.
    private static func dayInUTC(_ date: Date) -> String {
        date.formatted(
            Date.FormatStyle(locale: Locale(identifier: "en_US"), timeZone: .gmt).month(.wide).day())
    }

    private static func freeReads(_ n: Int) -> String {
        n == 1 ? "1 free AI read" : "\(groupedThousands(n)) free AI reads"
    }

    // The question before photos are sent to AI, and the one before a text is.
    static let photosQuestion = "Read your list with AI?"
    static let photosPermission = [photosPermissionReason, photosPermissionPrivacy]
    private static let photosPermissionReason =
        "AI can read handwriting, so you don't have to type your tunes. To do this, Crosstune sends your photos to Anthropic, an AI company."
    private static let photosPermissionPrivacy =
        "Only the photos you choose are sent. Crosstune doesn't keep them. Anthropic normally deletes them within 30 days, and doesn't use them to train AI."
    static let textQuestion = "Read this list with AI?"
    static let textPermission = [textPermissionReason, textPermissionPrivacy]
    private static let textPermissionReason =
        "Crosstune can't read this list on its own. AI can find the tunes in it. To do this, Crosstune sends the text of your list to Anthropic, an AI company."
    private static let textPermissionPrivacy =
        "Crosstune doesn't keep it. Anthropic normally deletes it within 30 days, and doesn't use it to train AI."
    static let under18 = "If you are under 18, ask a parent or guardian first."
    static let allowAndContinue = "Allow and Continue"
    static let notNow = "Not Now"

    static let notReadByAI = "AI didn't read this list. Check the tunes before you add them."

    static func freePlanReads(_ limit: Int) -> String {
        "The free plan includes \(limit == 1 ? "1 AI read" : "\(groupedThousands(limit)) AI reads"). Each photo or list uses one."
    }

    static let photosIntro = "Handwritten lists, printed lists, and screenshots of notes."
    static let dropPhotos = "Drop photos here"
    static let choosePhotosButton = "Choose Photos…"
    static let addPage = "Add Page"
    static let includeEveryPage = "Include every page of your list."
    static let addEveryPage = "Add every page of your list."
    static let helpWithPhotos = "Help with photos"
    static let photosHelpURL = URL(string: "\(helpURL.absoluteString)/photos")!
    static let photosSteps = [
        "Take a clear photo of each page, or a screenshot of your notes.", "Add all the pages here.",
        "Crosstune finds the tunes with AI. It asks you the first time.",
        "Check the tunes, fix any mistakes, and add them.",
    ]
    static let photosTip = "Good light and a flat page help Crosstune read handwriting."

    /// How many free reads are left, and how many of them the photos use.
    static func freeReadsLeft(_ left: Int, uses: Int) -> String {
        let count = "You have \(freeReads(left)) left."
        return uses == 0 ? count : "\(count) This uses \(groupedThousands(uses))."
    }

    /// Says that only the first `added` of the chosen photos were added, and why.
    static func photosLeftOut(added: Int, limit: PhotosLimit) -> String {
        let reason =
            switch limit {
            case .freeReads(let left): freeReadsLeft(left, uses: 0)
            case .oneImport(let most): "One import can have up to \(groupedThousands(most))."
            case .month(let left): "You can read \(groupedThousands(left)) more this month."
            }
        return switch added {
        case 0: reason
        case 1: "Only the first photo was added. \(reason)"
        default: "Only the first \(groupedThousands(added)) photos were added. \(reason)"
        }
    }

    // For a screen reader.
    static func removePage(_ number: Int) -> String { "Remove page \(number)" }

    static func page(_ number: Int) -> String { "Page \(number)" }
    static func page(_ number: Int, of total: Int) -> String { "Page \(number) of \(total)" }
    static func readingPage(_ number: Int, of total: Int) -> String { "Reading page \(number) of \(total)" }
    static let pageFailed = "Crosstune couldn't read this page. Try again, or take a clearer photo."
    static let pageNoConnection = "Crosstune couldn't read this page. Check your connection, then try again."
    static let noTunesOnPage = "No tunes found on this page."
    static let tryAgain = RecordingExportText.tryAgain
    // For a screen reader.
    static func tryAgain(page number: Int) -> String { "\(tryAgain), \(page(number))" }
    static let readingYourList = "Reading your list…"
    static let lineAsWritten = "The line as written"
    static let previousPage = "Previous Page"
    static let nextPage = "Next Page"

    public static let discardTitle = "Discard this import?"
    public static let discardMessage = "The tunes in this import will not be added to your catalog."

    public static let pasteLabel = "Your Tunes"
    public static let pastePlaceholder = "Paste your tunes, one per line"
    static let pastePlaceholderLarge = "Paste here. It doesn't need to be tidy."
    static let pasteNote = "Paste a list, spreadsheet cells, or links to tracks. It doesn't need to be tidy."
    static let pasteIntro = "A list, spreadsheet cells, or links to tracks."
    public static let chooseFileButton = "Choose File…"
    static let fileIntro = "Excel, CSV, or text."
    static let dropAFile = "Drop a file here"
    static let fileKinds = "Excel (.xlsx), CSV (.csv), or text (.txt)"
    public static let continueAction = "Continue"

    static let howItWorks = "How it works"
    private static let checkAndAdd = "Check the tunes and add them."
    static let pasteSteps = [
        "Copy your list from a notes app, a document, or a spreadsheet.", "Paste it here.", checkAndAdd,
    ]
    static let pasteTip = "Put each tune on its own line if you can. Keys and other details can stay on the line."
    static let fileSteps = [
        "Choose the file with your tunes.", "If it has columns, check that each one goes to the right place.",
        checkAndAdd,
    ]
    static let fileTip = "From Numbers or another app, export your list as Excel or CSV first."

    static let playlistPlaceholder = "Paste a link"
    static let spotifyComingSoon = "Spotify playlists are coming soon. Apple Music and TIDAL links work now."
    static let privatePlaylist =
        "Crosstune can't open this playlist. Make sure it is shared or public, then try again."
    static let pastePlaylistLink = "Paste a link to an Apple Music or TIDAL playlist."
    static let readingYourPlaylist = "Reading your playlist…"
    static let playlistPartlyRead = "Only part of this playlist was read. Try again to read the rest."
    static func continueWith(tunes n: Int) -> String { "\(continueAction) with \(CatalogSearch.tunesTitleCase(n))" }
    static let musicServiceTimedOut = "The music service took too long. Try again."
    static let playlistNotRead = "Crosstune couldn't read this playlist. Try again."
    static let playlistsUnavailable =
        "Playlist links are not available right now. Try again later, or paste your list."
    static let whereToFindTheLink = "Where to find the link"
    static let whereToFindTheLinkOf = [
        (service: "Apple Music:", step: "Share the playlist, then copy its link."),
        (service: "TIDAL:", step: "Make the playlist public, then copy its link."),
        (service: "Spotify:", step: "Coming soon."),
    ]
    static let playlistSteps = [
        "Copy the playlist's link.\nApple Music: share the playlist first.\nTIDAL: make the playlist public first.",
        "Paste the link here.", checkAndAdd,
    ]
    static let playlistTip = "Crosstune can't open a private playlist."
    static let helpWithPlaylists = "Help with playlists"
    static let playlistsHelpURL = URL(string: "\(helpURL.absoluteString)/playlists")!

    static let googleSheetsComingSoon = "Coming soon"
    static let continueWithGoogle = "Continue with Google"
    static let sheetsHeading = "Choose a sheet from Google"
    static let sheetsNotes = [
        "Sign in to Google, then choose the sheet with your tunes. Crosstune can open only the sheet you choose.",
        googleMentionsEditing,
    ]
    static let sheetsIntro = "Choose a sheet from your Google account."
    static let sheetsNoteLarge = "Crosstune can open only the sheet you choose. \(googleMentionsEditing)"
    private static let googleMentionsEditing =
        "Google will also mention editing. Crosstune only reads your sheet and never changes it."
    static let sheetsSteps = [
        "Sign in to Google.", "Choose the sheet with your tunes.", "If it has several tabs, choose one.",
        "Check that each column goes to the right place, then add your tunes.",
    ]
    static let sheetsTip = "Your columns can have any names and be in any order."
    static let sheetRefused = "Google didn't give access to the sheet. Try again and allow access."
    static let sheetTooLarge =
        "This sheet has too much in it to import. Split it into smaller sheets, then try again."
    static let noTunesInSheet = "No tunes found in this sheet."
    static let helpWithSheets = "Help with Google Sheets"
    static let sheetsHelpURL = URL(string: "\(helpURL.absoluteString)/google-sheets")!

    // For a screen reader, on the progress view of what is read.
    static let readingFile = "Reading the file"
    static let readingText = "Reading the text"
    static let lookingUpLinks = "Looking up links"
    static func linksLookedUp(_ done: Int, of total: Int) -> String {
        "\(groupedThousands(done)) of \(groupedThousands(total)) \(total == 1 ? "link" : "links")"
    }

    static let tabsNote = "Import one now, and the others after."
    static let columnsNote = "Change any column that looks wrong."
    /// Over the tunes, where the columns are their headings.
    static let checkTheColumns = "Check that each column goes to the right place."
    static let yourColumns = "Your Columns"
    static let firstRowIsColumnNames = "First Row Is Column Names"
    static let columnGoesTo = "Column goes to"
    static let chooseTitleColumn = "Choose the column that has the titles."
    // The groups in the menu of a tuning column that can be for several instruments.
    static let suggested = "Suggested"
    static let moreTunings = "More Tunings"
    static let otherColumns = "Other Columns"
    @MainActor public static var back: String { FindRecordingsSheet.back }

    public static let oneFileOnly = "Crosstune can import one file at a time."
    public static let pasteTooLarge = "This text is too long to import. Paste a smaller part of it, then try again."
    public static let textFileTooLarge =
        "This file has too much in it to import. Split it into smaller files, then try again."
    static let workbookTooLarge =
        "This spreadsheet has too much in it to import. Save the sheet with your tunes as a CSV file, then try again."
    static let fileLocked = "This file has a password. Remove the password, then try again."
    static let fileNotReadable =
        "Crosstune can't open this file. Save it as Excel (.xlsx) or CSV (.csv), then try again."
    static let noTunesInFile = "No tunes found in this file."

    public static let statusLabel = TuneFieldLabels.status
    public static let listLabel = "Add These to a List"
    public static let noList = "Don't Add"
    public static let newList = "New List"
    @MainActor public static var listNameLabel: String { ListNameSheet.nameLabel }

    public static let noTunesFound = "No tunes found."
    public static let hardToRead = "Hard to read"
    public static let shortenedNote = "Shortened to \(Vocabulary.Limits.Tune.title) characters"
    public static let overLimitNote =
        "Only the first \(importTuneLimit) tunes are shown. Import the rest separately."
    static let playlistOverLimitNote =
        "Only the first \(importTuneLimit) tunes are shown. To import the rest, put them in another playlist."

    public static let editTune = TuneFormSheet.title
    public static let setForAll = "Set for All"
    /// The button that opens a popover, on the Mac.
    public static let setForAllMenu = "\(setForAll)…"
    public static let clickToChange = "Click any value to change it."
    public static let tapToChange = "Tap any value to change it."

    public static let sameNameQuestion = "Are they the same tune, or different tunes that share a name?"
    public static let howMergingWorks = "How merging works"
    public static let mergeHelpURL = URL(string: "\(helpURL.absoluteString)#tunes-with-the-same-name")!
    public static let merge = "Merge"
    public static let keepBoth = "Keep Both"
    public static let mergeAll = "Merge All"
    public static let keepBothForAll = "Keep Both for All"
    public static let mergeWithWhich = "Merge with Which Tune?"
    public static let thisList = "This list"
    public static let yourCatalog = "Your catalog"
    public static let noDetails = "No details"
    public static let mergesBothLinks = "Adds one tune with both links."
    public static let mergesIntoOne = "Adds one tune."
    public static let mergeTuneGone =
        "A tune you chose to merge with is no longer in your catalog. Check your choices, then add again."
    public static let listGone = "The list you chose was deleted. Check your choices, then add again."
    private static let restoresFromArchive = "Brings this tune back from your archive."

    public static let whichInstrument = "Which instrument are these tunings for?"
    public static let anotherInstrument = "Another Instrument"
    public static let dontImportTunings = "Don't Import Tunings"
    public static let change = "Change"
    public static let tuningHasNoInstrument = "Crosstune can't tell which instrument these tunings are for."

    /// For a screen reader, once the last question has its answer.
    public static let nothingLeftToChoose = "Nothing left to choose"

    public static let importAnotherList = "Import Another List"
    public static let importAnotherNote =
        "Keep tunes somewhere else too? Import another list. Crosstune asks before it merges tunes with the same name."

    public static let whatCanIPaste = "What can I paste?"
    public static let helpWithImporting = "Help with importing"
    public static let helpURL = URL(string: "https://crosstune.app/help/import")!
    static let helpWithPasting = "Help with pasting"
    static let pasteHelpURL = URL(string: "\(helpURL.absoluteString)/paste")!
    static let helpWithFiles = "Help with files"
    static let filesHelpURL = URL(string: "\(helpURL.absoluteString)/files")!
    static let helpWithColumns = "Help with columns"
    static let columnsHelpURL = URL(string: "\(filesHelpURL.absoluteString)#check-the-columns")!

    /// How many tabs a file has. `name` is the file's without its extension.
    static func tabs(_ n: Int, inFile name: String) -> String { "\"\(name)\" has \(groupedThousands(n)) tabs." }
    static func rows(_ n: Int) -> String { n == 1 ? "1 row" : "\(groupedThousands(n)) rows" }

    static func columnsFound(tunes: Int, columns: Int) -> String {
        let counted = columns == 1 ? "1 column" : "\(groupedThousands(columns)) columns"
        return "Crosstune found \(CatalogSearch.tunes(tunes)) in \(counted)."
    }

    /// Stands for a name that a column does not have, by its place counted from 1.
    static func unnamedColumn(_ place: Int) -> String { "Column \(place)" }
    /// Tells a column from others with the same name.
    static func repeatedColumn(_ name: String, place: Int) -> String { "\(name), \(unnamedColumn(place))" }
    /// Names the button that changes what a column goes to.
    static func column(_ name: String, goesTo target: String) -> String { "\(name): \(target)" }
    /// Why a column waits, where the reason is not beside it.
    static func columnReason(_ name: String, _ reason: String) -> String { "\(name): \(reason)" }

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

    // The names of a row's other controls, for a screen reader.
    static func editTune(_ title: String) -> String { "Edit \(title)" }
    static func merge(_ title: String) -> String { "Merge \(title)" }
    static func keepBoth(_ title: String) -> String { "Keep both of \(title)" }
    static func key(of title: String) -> String { "Key of \(title)" }
    static func status(of title: String) -> String { "Status of \(title)" }
    static func moreDetails(of title: String) -> String { "More details of \(title)" }

    /// What the main button does. Merges beside new tunes are not in the count.
    static func writeTunes(added: Int, merged: Int) -> String {
        added == 0 && merged > 0
            ? "Merge \(CatalogSearch.tunesTitleCase(merged))" : "Add \(CatalogSearch.tunesTitleCase(added))"
    }

    /// The title of the last page, which says what the import did.
    static func done(added: Int, merged: Int) -> String {
        if merged == 0 { return "\(CatalogSearch.tunes(added)) added" }
        return added == 0
            ? "\(CatalogSearch.tunes(merged)) merged"
            : "\(CatalogSearch.tunes(added)) added, \(groupedThousands(merged)) merged"
    }

    public static func notImported(_ values: [String]) -> String {
        "Not imported: \(values.joined(separator: ", "))"
    }

    /// Names instruments inside a sentence, with a capital only at its start. With no instrument in
    /// `played`, each has its full name.
    private static func instrumentsInText(_ instruments: [String], played: Set<String> = []) -> String {
        list(
            instruments.enumerated().map { index, instrument in
                let name = Vocabulary.instrumentName(instrument, played: played)
                return index == 0 ? name : name.lowercased()
            })
    }

    private static func list(_ parts: [String]) -> String {
        parts.formatted(.list(type: .and).locale(Locale(identifier: "en")))
    }

    /// Says that Add turns the instruments on in Settings.
    public static func turnsOn(_ instruments: [String]) -> String {
        "\(instrumentsInText(instruments)) will also be on in Settings, so your tunes show these tunings."
    }

    /// Why the page asks, when every instrument has every tuning. Leave `played` empty beside a menu
    /// that has the full names.
    static func allUseTunings(_ instruments: [String], played: Set<String> = []) -> String {
        let names = instrumentsInText(instruments, played: played)
        let both = instruments.count == 2 ? "both" : "all"
        return "\(names) \(both) use these tunings, so Crosstune can't tell which one you mean."
    }

    /// Why the page did not ask about the instruments. `turnedOn` holds the ones that Add turns on in
    /// Settings, which can be none when a merge leaves the tunings out.
    static func onlyInstruments(_ instruments: [String], turnedOn: [String]) -> String {
        let isOne = instruments.count == 1
        let reason =
            isOne ? "Only this instrument uses these tunings." : "Only these instruments use these tunings."
        if turnedOn.isEmpty { return reason }
        if turnedOn.count < instruments.count { return "\(reason) \(turnsOn(turnedOn))" }
        return "\(reason) \(isOne ? "It" : "They") will also be on in Settings, so your tunes show them."
    }

    static func tuningsFound(_ n: Int) -> String {
        n == 1 ? "1 tune in this list has a tuning." : "\(CatalogSearch.tunes(n)) in this list have a tuning."
    }

    /// For a screen reader: the Change button and what is chosen now.
    static func changeInstrument(_ chosen: LooseTuningAnswer?, played: Set<String>) -> String {
        guard case .instrument(let instrument) = chosen else { return "\(change), \(dontImportTunings)" }
        return "\(change) \(Vocabulary.instrumentName(instrument, played: played))"
    }

    /// How many rows share a name with a tune of the catalog.
    static func sameNameInCatalog(_ n: Int) -> String {
        n == 1
            ? "1 tune in this list has the same name as a tune in your catalog."
            : "\(CatalogSearch.tunes(n)) in this list have the same name as tunes in your catalog."
    }

    /// How many rows share a name only with an earlier row.
    static func sameNameInList(_ n: Int) -> String {
        n == 1
            ? "1 tune in this list has the same name as another tune in it."
            : "\(CatalogSearch.tunes(n)) in this list have the same name as other tunes in it."
    }

    /// How many tracks a playlist gave.
    static func tracks(_ n: Int, from service: PlaylistLink) -> String {
        let name =
            switch service {
            case .appleMusic: "Apple Music"
            case .tidal: "TIDAL"
            case .spotify: "Spotify"
            }
        return "\(tracks(n)) from \(name)."
    }
    /// How many tracks of a playlist share one name.
    static func tracksWithSameName(_ n: Int) -> String { "\(tracks(n)) have the same name." }
    private static func tracks(_ n: Int) -> String { n == 1 ? "1 track" : "\(groupedThousands(n)) tracks" }

    static func sameNameHeader(_ n: Int) -> String { withCount("Same Name", n) }
    static func hardToReadHeader(_ n: Int) -> String { withCount("Hard to Read", n) }
    static func tunesHeader(_ n: Int) -> String { withCount("Tunes", n) }
    static func tuningsHeader(_ n: Int) -> String { withCount("Tunings", n) }

    private static func withCount(_ label: String, _ n: Int) -> String { "\(label) (\(groupedThousands(n)))" }

    /// `pages` counts the photos that the tunes are on.
    static func tunesFound(_ n: Int, onPages pages: Int = 0) -> String {
        let found = "\(CatalogSearch.tunes(n)) found"
        return pages > 1 ? "\(found) on \(groupedThousands(pages)) pages" : found
    }
    static func leftToChoose(_ n: Int) -> String { "\(groupedThousands(n)) left to choose" }

    /// Under the status for all tunes, when they do not share one.
    static func mixedStatus(_ n: Int) -> String {
        "\(BulkEditForm.mixed). Choosing one changes all \(CatalogSearch.tunes(n))."
    }

    /// Names a row by its place in the list, counted from 1.
    static func tuneOfList(_ place: Int) -> String { "Tune \(groupedThousands(place))" }
    /// Names a track by its place in the playlist, counted from 1.
    static func trackOfPlaylist(_ place: Int) -> String { "Track \(groupedThousands(place))" }

    /// Tells a row, or a field of it, from others with the same name.
    static func repeatedName(_ name: String, place: Int) -> String { "\(name), \(tuneOfList(place))" }

    static func learnedFrom(_ names: [String]) -> String { "from \(names.joined(separator: ", "))" }

    static func keepsBoth(_ title: String, candidates: Int) -> String {
        candidates > 1 ? "Adds another \(title)." : "Adds a second \(title)."
    }

    /// What a merge into a catalog tune writes. While the row's tuning waits for an answer, the merge
    /// can still add it, so the note never says that nothing else changes.
    static func merges(_ change: MergeChange, isTuningWaiting: Bool, played: Set<String>) -> String? {
        let details = mergedDetails(change.added, played: played)
        let adds = details.isEmpty ? nil : "Adds \(list(details))."
        if change.unarchives { return [restoresFromArchive, adds].compactMap(\.self).joined(separator: " ") }
        if isTuningWaiting { return adds }
        return adds.map { "\($0) Changes nothing else." } ?? "Changes nothing."
    }

    private static let linksLabel = "Links"

    /// The name of each value that a merge adds, in the order of the tune form.
    private static func mergedDetails(_ added: FoundTune, played: Set<String>) -> [String] {
        func label(_ label: String, _ isAdded: Bool) -> [String] { isAdded ? [label] : [] }
        let tunings = Vocabulary.instruments.filter { added.tunings[$0] != nil }
        let tuningLabels =
            tunings.count == 1
            ? [TuneFieldLabels.tuning] : tunings.map { TuneFieldLabels.tuning($0, played: played) }
        let capoLabels = Vocabulary.instruments
            .filter { added.capos[$0] != nil && added.tunings[$0] == nil }
            .map { TuneFieldLabels.capo($0, played: played) }
        let groups: [[String]] = [
            label(TuneFieldLabels.alternateTitles, !added.alternateTitles.isEmpty),
            label(TuneFieldLabels.key, added.key != nil),
            label(TuneFieldLabels.partMode(0), !added.modes.isEmpty),
            tuningLabels,
            capoLabels,
            label(TuneFieldLabels.composer, !added.composerNames.isEmpty),
            label(TuneFieldLabels.genre, added.genre != nil),
            label(TuneFieldLabels.tuneType, added.tuneType != nil),
            label(TuneFieldLabels.timeSignature, added.timeSignature != nil),
            label(TuneFieldLabels.partStructure, added.partStructure != nil),
            label(TuneFieldLabels.learnedFrom, !added.learnedFromNames.isEmpty),
            label(TuneFieldLabels.learnedOn, added.learnedOn != nil),
            label(TuneFieldLabels.notes, added.notes != nil),
            label(added.links.count == 1 ? LinkSheet.linkHeader : linksLabel, !added.links.isEmpty),
        ]
        return groups.flatMap(\.self)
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
        case .permission(.textFile), .file: ImportCopy.file
        case .tab: ImportCopy.chooseATab
        case .columns: ImportCopy.columns
        case .review: ImportCopy.review
        case .editTune: ImportCopy.editTune
        case .setForAll: ImportCopy.setForAll
        }
    }
}
