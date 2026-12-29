import CrosstuneCommands

/// A place that an import brings tunes from.
public enum ImportSource: Hashable, Sendable, CaseIterable {
    case photos, googleSheets, paste, playlistLink, file

    var needsConnection: Bool {
        switch self {
        case .photos, .googleSheets, .playlistLink: true
        case .paste, .file: false
        }
    }

    /// Whether Crosstune's own servers read it. Google Sheets are read with the person's Google
    /// account, so they need no import service.
    var needsImportService: Bool {
        switch self {
        case .photos, .playlistLink: true
        case .googleSheets, .paste, .file: false
        }
    }

    var page: ImportPage {
        switch self {
        case .photos: .photos
        case .googleSheets: .sheets
        case .paste: .paste
        case .playlistLink: .link
        case .file: .file
        }
    }
}

/// One page of the import sheet.
public enum ImportPage: Hashable, Sendable {
    /// What the permission to read with AI is for.
    public enum Permission: Hashable, Sendable {
        case photos, text, textFile
    }

    /// Where the person chooses a source.
    case source
    case permission(Permission)
    case photos, paste, link, sheets, file
    /// Chooses one tab of a workbook.
    case tab
    case columns
    /// Shows the progress of a long read.
    case reading
    case review
    /// Edits one row of the review, given by its key.
    case editTune(row: String)
    /// Sets a value on every tune of the review.
    case setForAll
    case done(added: Int, merged: Int)

    /// Whether the person starts the page by giving a text in its one field.
    var opensInField: Bool { self == .paste || self == .link }

    /// Whether the page opens over the review, which stays as it was under it.
    var isReviewDetail: Bool {
        switch self {
        case .editTune, .setForAll: true
        default: false
        }
    }

    /// A page that only leads on, so Back from the next page passes it.
    fileprivate var isPassing: Bool {
        switch self {
        case .permission, .reading: true
        default: false
        }
    }
}

/// What the page after a source page was made from. Going on with the same data opens that page
/// again, with the person's edits.
enum ImportBasis: Equatable, Sendable {
    case text(String)
    /// Every photo that the person had given, and the ones among them that had tunes. The others can
    /// still be read.
    case photos(given: [PhotoPage.ID], withTunes: [PhotoPage.ID])
    /// The link of a playlist.
    case playlist(String)
    /// The link of a playlist whose read stopped before its end.
    case partOfPlaylist(String)
    /// The tab of the opened file, by its place.
    case tab(Int)
    /// The columns of the opened table.
    case columns(ColumnChoices)
}

/// The pages the person opened, with the ones that Back left still ahead, as in a browser.
struct ImportPageHistory: Equatable, Sendable {
    private struct Visit: Equatable {
        let page: ImportPage
        var basis: ImportBasis?
    }

    private var visits: [Visit]
    private var index = 0

    init(from page: ImportPage = .source) {
        visits = [Visit(page: page, basis: nil)]
    }

    var current: ImportPage { visits[index].page }
    var canGoBack: Bool { index > 0 }
    /// The page that Back leads to, when there is one.
    var previous: ImportPage? { index > 0 ? visits[index - 1].page : nil }
    /// The page that Back left, when there is one.
    var next: ImportPage? { visits.indices.contains(index + 1) ? visits[index + 1].page : nil }

    var currentBasis: ImportBasis? { visits[index].basis }
    /// What the next page was made from, when there is one that says so.
    var nextBasis: ImportBasis? { visits.indices.contains(index + 1) ? visits[index + 1].basis : nil }

    /// What the last visit of `page` was made from, when there is one that says so.
    func basis(of page: ImportPage) -> ImportBasis? { visits.last { $0.page == page }?.basis }

    func contains(_ page: ImportPage) -> Bool { visits.contains { $0.page == page } }

    /// Whether the next page, whichever it is, was made from `basis`.
    func isNext(from basis: ImportBasis) -> Bool { nextBasis == basis }

    /// Says that the page that shows was made again from other data.
    mutating func remakeCurrent(from basis: ImportBasis) { visits[index].basis = basis }

    /// Opens a new page in place of any page ahead. When one page that only leads on follows another,
    /// the pages ahead stay.
    mutating func open(_ page: ImportPage, from basis: ImportBasis? = nil) {
        if page.isPassing, current.isPassing {
            visits[index] = Visit(page: page, basis: basis)
            return
        }
        visits = visits[...index].filter { !$0.page.isPassing } + [Visit(page: page, basis: basis)]
        index = visits.count - 1
    }

    /// Opens a page that only leads on, and keeps the pages ahead.
    mutating func openBeforeNext(_ page: ImportPage) {
        if current.isPassing { visits.remove(at: index) } else { index += 1 }
        visits.insert(Visit(page: page, basis: nil), at: index)
    }

    /// Goes back to a page that only leads on, and keeps the page that shows ahead.
    mutating func goBack(toNew page: ImportPage) {
        visits.insert(Visit(page: page, basis: nil), at: index)
    }

    /// Opens the page ahead again. Check ``next`` or ``isNext(from:)`` first. A page that only leads
    /// on does not stay behind.
    mutating func goForward() {
        guard next != nil else { return }
        if current.isPassing { visits.remove(at: index) } else { index += 1 }
    }

    /// Goes back one page. A page that only leads on does not stay ahead, since what it did has
    /// stopped.
    mutating func goBack() {
        guard index > 0 else { return }
        if current.isPassing { visits.remove(at: index) }
        index -= 1
    }

    /// Goes back to the last visit of `page`, or nowhere when there is none.
    mutating func goBack(to page: ImportPage) {
        index = visits[...index].lastIndex { $0.page == page } ?? index
    }
}
