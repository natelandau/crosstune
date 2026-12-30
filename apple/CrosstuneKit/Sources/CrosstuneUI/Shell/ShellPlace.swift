import CrosstuneAnalytics
import Observation
import SwiftUI

/// Where the musician is in one window: the destination, the list, and the tune on screen. The
/// shell keeps it above the layout switch, and the iPhone and iPad shells read the same tab
/// fields, so resizing an iPad window between them keeps the same tab, list, and tune. The Mac
/// split view reads the sidebar and detail fields.
@MainActor @Observable
final class ShellPlace {
    /// The Mac split view's sidebar row. Going to the recordings while Map is chosen closes what
    /// another screen opened in the detail column.
    var sidebar: SidebarItem = .catalog {
        didSet {
            if sidebar != oldValue, sidebar == .recordings, recordingsMap.view == .map { closePagesOverMap() }
        }
    }
    /// The tune in the Mac split view's detail column, and the recording page over it, under
    /// which the tune stays mounted.
    var detailPath = PagePath()
    /// The iPhone and iPad shells' tab. A change to any tab but Settings closes the compact
    /// window's Settings sheet.
    var tab: Destination = .catalog {
        didSet { if tab != oldValue, tab != .settings { closeSettingsSheet() } }
    }
    /// Whether the scene's saved tab replaces `tab` as the shell appears. False keeps a tab chosen
    /// before the shell shows, as a sample screen's.
    var restoresTab = true
    /// The list open on the Lists tab.
    var tabList: String? {
        didSet {
            // A tune pushed over one list, or a place scrolled to in it, does not belong to the next.
            if tabList != oldValue {
                tabPaths[.lists] = nil
                scrollAnchors[.lists] = nil
            }
        }
    }
    /// What each tab has open over its screen: pushed on iPhone, in the detail column on iPad. Every
    /// write closes the compact window's Settings sheet.
    var tabPaths: [Destination: PagePath] = [:] {
        didSet { closeSettingsSheet() }
    }
    /// The last recording page asked for in this window, until that page reports it opened.
    /// Observed, so a page already on show takes a fresh request for its own recording.
    private(set) var unreportedOpen: PageOpen?
    /// The row each destination's list keeps at its top, which every iPad tab showing that
    /// destination shares.
    var scrollAnchors: [Destination: String] = [:]
    /// The Recordings screen's choice of list or map, and the map's own state.
    let recordingsMap = RecordingsMapModel()
    /// The recording page on show, from its first appearance until it has left.
    @ObservationIgnored private var shownPage: RecordingPageModel?
    /// The page on show as the window changed between the compact and regular shells, until
    /// the page built again in the new shell takes it over, the window changes again, or
    /// another page opens.
    @ObservationIgnored private var carriedPage: RecordingPageModel?
    /// The recordings selected as the shell changed, until the Recordings screen built again in
    /// the new shell takes them over. The present one ends its selection as it leaves.
    @ObservationIgnored private var carriedSelection: TuneSelection?
    /// The carried page until views in the new shell show it, so the views it leaves behind
    /// hand it over rather than take it off show.
    @ObservationIgnored private weak var handingOver: RecordingPageModel?

    /// Whether the window is compact, where Settings is a sheet rather than a tab. The shell picks
    /// its layout from this rather than the size class, so ``widened()`` runs before the compact
    /// shell is torn down.
    var isCompact = false
    /// Whether the window is an iPhone's held sideways, the only window with a compact height.
    var isSideways = false
    /// Whether `isCompact` has been set from the window, which happens as the shell appears.
    private(set) var knowsSize = false
    /// Whether the Settings sheet is up over a compact window.
    var settingsSheetShown = false
    /// The ``ShellPresentedSheet`` that is open, and what presents it. Its host never changes while it
    /// shows, since a sheet that moves is a new sheet and loses what was typed in it.
    private var presented: (sheet: ShellPresentedSheet, host: ShellSheetHost)?
    /// What the view that opened the ``ShellPresentedSheet`` does once it closes. A change of the
    /// window can make that view again, so it cannot wait for this itself.
    @ObservationIgnored private var onPresentedSheetClosed: (() -> Void)?
    /// What becomes of the Settings sheet once the ``ShellPresentedSheet`` closes.
    private enum SettingsSheetChange {
        /// The window narrowed on the Settings tab under the other sheet, and can present only one.
        case opens
        /// The person went elsewhere, such as from a widget, while the other sheet lay over Settings.
        case closes
    }
    @ObservationIgnored private var changeAfterPresentedSheet: SettingsSheetChange?
    /// Whether the catalog replaces a saved Settings tab, which a compact window lacks,
    /// until the musician closes the Settings sheet or the window widens.
    private(set) var catalogReplacesSettings = false
    /// The page open in the iPad Settings tab's detail column, and the root's page the compact
    /// window's sheet is on, so a size change keeps the same page.
    var settingsPage: SettingsPage?
    /// The pages pushed in the compact window's Settings sheet. The sheet keeps them between
    /// showings, so it reopens where it was left.
    var settingsPath = NavigationPath() {
        didSet {
            // A page popped on iPhone must not come back in the iPad detail column when the
            // window widens.
            if settingsPath.isEmpty { settingsPage = nil }
        }
    }

    /// Whether the Recordings screen draws its map beside its list and fills its tab, on an iPhone
    /// held sideways. The largest iPhones are not compact there.
    var recordingsFillSidewaysTab: Bool { isSideways && recordingsMap.view == .map }

    /// Whether `destination`'s screen fills its tab, so what it opens is pushed over it rather than
    /// shown in a detail column.
    func pushesPages(in destination: Destination) -> Bool {
        isCompact || (destination == .recordings && recordingsFillSidewaysTab)
    }

    /// Shows `destination` in the iPhone and iPad tabs: its tab, with nothing open, and the
    /// compact window's Settings sheet down unless `destination` is Settings.
    func showTabRoot(_ destination: Destination) {
        if destination == .settings {
            settingsPage = nil
            settingsPath = NavigationPath()
        } else {
            tabPaths[destination] = nil
        }
        if destination == .lists { tabList = nil }
        tab = destination
    }

    /// Opens list `id` in the iPhone and iPad tabs, from outside the Lists tab.
    func openList(_ id: String) {
        tabList = id
        tab = .lists
        // The list can be the one that is open already.
        closeSettingsSheet()
    }

    /// Opens a tune from outside any tab's own screens: in the Mac detail column, beside the
    /// catalog where the tuner fills it, and on iPhone and iPad in the tab on show where that tab
    /// shows tunes, else in the catalog's.
    func openTune(_ tuneID: String) {
        #if os(macOS)
            if sidebar == .tuner { sidebar = .catalog }
            detailPath.recording = nil
            detailPath.tune = tuneID
        #else
            openTuneInTabs(tuneID)
        #endif
    }

    /// Opens a tune in the iPhone and iPad tabs: in the tab on show where that tab shows tunes,
    /// else in the catalog's. Over a recording page that is itself pushed, the tune is pushed over
    /// the page, so Back returns to it, unless the page sits over that same tune, which the page then
    /// goes back to. Elsewhere it takes the tab's tune and closes the page.
    func openTuneInTabs(_ tuneID: String) {
        if showsTunes(tab), pushesPages(in: tab), let path = tabPaths[tab], path.recording != nil, path.tune != tuneID {
            tabPaths[tab]?.pageTune = tuneID
            return
        }
        if !showsTunes(tab) { tab = .catalog }
        tabPaths[tab, default: PagePath()].recording = nil
        tabPaths[tab, default: PagePath()].tune = tuneID
    }

    /// Opens recording `id`'s page from outside any tab's own screens: over the Mac detail
    /// column's tune, or its map alone as ``openRecordingPageInTabs(_:source:)`` says, beside the
    /// recordings where the tuner fills the window, and on iPhone and iPad over the tab on show
    /// where that tab shows tunes, else in the Recordings tab. The page shows `tab`, or Listen when
    /// nil, and reports `source` as where it was asked for.
    func openRecordingPage(_ id: String, tab: RecordingPageTab? = nil, source: ActionSource) {
        unreportedOpen = PageOpen(recordingID: id, tab: tab, source: source)
        // A page the musician opens starts afresh, whatever an earlier width change carried.
        carriedPage = nil
        handingOver = nil
        #if os(macOS)
            if sidebar == .tuner { sidebar = .recordings }
            if sidebar == .recordings, liesOverMapAlone(source) { closePagesOverMap() }
            detailPath.recording = id
        #else
            openRecordingPageInTabs(id, source: source)
        #endif
    }

    /// The request for recording `id`'s page still to report, once: nil when there is none, as for
    /// a page that shows again on its own.
    func takeUnreportedOpen(of id: String) -> PageOpen? {
        guard let open = unreportedOpen, open.recordingID == id else { return nil }
        unreportedOpen = nil
        return open
    }

    /// Registers `page` as the one on show. A change between the compact and regular shells
    /// builds the page's views again, which take over the same page, with its practice, its
    /// tab, and its trim or split editor.
    func pageShown(_ page: RecordingPageModel) {
        shownPage = page
        if handingOver === page { handingOver = nil }
    }

    /// `page` has left, so a shell built for a new width never takes it over. A page that has
    /// since taken its place stays registered.
    func pageLeft(_ page: RecordingPageModel) {
        if carriedPage === page { carriedPage = nil }
        guard shownPage === page else { return }
        shownPage = nil
    }

    /// Whether `page` waits for the shell built for a new width to take it over, so its views
    /// going away is no leaving.
    func carries(_ page: RecordingPageModel) -> Bool {
        handingOver === page
    }

    /// The page for recording `id` that was on show as the shell changed, once: nil for any
    /// other page, which starts afresh.
    func takeCarriedPage(of id: String) -> RecordingPageModel? {
        guard let carried = carriedPage, carried.recordingID == id else { return nil }
        carriedPage = nil
        return carried
    }

    /// The selection of recordings to go on with after the shell changed, once.
    func takeCarriedSelection() -> TuneSelection? {
        defer { carriedSelection = nil }
        return carriedSelection
    }

    /// Opens recording `id`'s page in the iPhone and iPad tabs: over the tab on show where that
    /// tab shows tunes, else in the Recordings tab. Reopening the page on show takes it back from
    /// a tune pushed over it. A page opened from the Recordings screen's own rows while Map is
    /// chosen lies over the map alone, so it closes back to the map rather than to an earlier tune.
    func openRecordingPageInTabs(_ id: String, source: ActionSource? = nil) {
        if !showsTunes(tab) { tab = .recordings }
        if tab == .recordings, liesOverMapAlone(source) { closePagesOverMap() }
        tabPaths[tab, default: PagePath()].recording = id
        tabPaths[tab]?.pageTune = nil
    }

    /// Whether a page asked for from `source` on the Recordings screen lies over the map with no
    /// tune between them.
    private func liesOverMapAlone(_ source: ActionSource?) -> Bool {
        recordingsMap.view == .map && (source == .recordings || source == .recordingsMap)
    }

    /// How the Recordings screen shows the recordings, for a control that sets it. Choosing Map
    /// closes the recording and the tune open in the detail column.
    var recordingsView: RecordingsViewChoice {
        get { recordingsMap.view }
        set {
            if newValue == .map, recordingsMap.view != .map { closePagesOverMap() }
            recordingsMap.view = newValue
        }
    }

    /// Closes what is open over the recordings map, in the Mac's detail column and in the iPhone and
    /// iPad tab. Call it as the person goes to the map, which an earlier page would cover.
    private func closePagesOverMap() {
        detailPath = PagePath()
        tabPaths[.recordings] = nil
    }

    /// Opens the new-tune draft: in the Mac detail column, beside the catalog where the tuner
    /// fills it, and on iPhone and iPad on the catalog's tab.
    func openNewTune(source: ActionSource) {
        let draft = NewTuneDraft.id(source: source)
        #if os(macOS)
            if sidebar == .tuner { sidebar = .catalog }
            detailPath.recording = nil
            detailPath.tune = draft
        #else
            tab = .catalog
            tabPaths[.catalog, default: PagePath()].recording = nil
            tabPaths[.catalog, default: PagePath()].tune = draft
        #endif
    }

    /// Closes the compact window's Settings sheet as the tab changes or a tab's path is written,
    /// since anything opened in the tabs would otherwise sit unseen under the sheet. Settings has no
    /// tab path, and choosing its tab keeps the sheet. The sheet keeps its pages, so it reopens
    /// where it was left. Does nothing with no sheet up, which keeps a restored Settings tab saved
    /// as the scene's.
    ///
    /// A ``ShellPresentedSheet`` over it would be lost with it, so then it closes after that one.
    private func closeSettingsSheet() {
        changeAfterPresentedSheet = nil
        guard settingsSheetShown else { return }
        if presented?.host == .settingsSheet {
            changeAfterPresentedSheet = .closes
        } else {
            settingsSheetChanged(shown: false)
        }
    }

    /// Whether a tab's screen opens tunes: the catalog, the recordings, and an open list.
    private func showsTunes(_ destination: Destination) -> Bool {
        switch destination {
        case .catalog, .recordings: true
        case .lists: tabList != nil
        case .tuner, .settings: false
        }
    }

    /// Opens `page` from the Settings root: in the Settings sheet over a compact window, on the
    /// Settings tab otherwise.
    func showSettingsPage(_ page: SettingsPage) {
        if isCompact {
            settingsPage = page
            settingsPath = NavigationPath([page])
            showSettings()
        } else {
            showTabRoot(.settings)
            settingsPage = page
            settingsPath.append(page)
        }
    }

    /// Opens the Settings sheet over a compact window where it was left.
    func showSettings() {
        changeAfterPresentedSheet = nil
        settingsSheetShown = true
    }

    /// Takes the sheet's own show or dismiss. ``widened()`` takes the sheet down itself, so a
    /// dismissal that arrives once the window is no longer compact is no close by the person.
    func settingsSheetChanged(shown: Bool) {
        guard shown || isCompact else { return }
        settingsSheetShown = shown
        guard !shown else { return }
        catalogReplacesSettings = false
        // The sheet over Settings goes with it.
        if presented?.host == .settingsSheet {
            presented = nil
            reportPresentedSheetClosed()
        }
        changeAfterPresentedSheet = nil
    }

    /// Opens a sheet of the shell over what the window shows: the Settings sheet while that is
    /// up, else the window itself. Does nothing while one is open, whose typed work would go.
    ///
    /// - Parameter onClosed: Runs once the sheet has closed, and never for a sheet that did not open.
    func openSheet(_ sheet: ShellPresentedSheet, onClosed: @escaping () -> Void = {}) {
        guard presented == nil else { return }
        presented = (sheet, .presenting(settingsSheetShown: settingsSheetShown))
        onPresentedSheetClosed = onClosed
    }

    /// Tells what opened the ``ShellPresentedSheet`` that it closed, once.
    private func reportPresentedSheetClosed() {
        let onClosed = onPresentedSheetClosed
        onPresentedSheetClosed = nil
        onClosed?()
    }

    /// The open ``ShellPresentedSheet``, for the host that presents it.
    func presentedSheet(from host: ShellSheetHost) -> Binding<ShellPresentedSheet?> {
        Binding { [self] in
            presented?.host == host ? presented?.sheet : nil
        } set: { [self] sheet in
            if sheet == nil, presented?.host == host { presented = nil }
        }
    }

    /// Puts Settings where the window's size wants it, or closes it when the person went elsewhere,
    /// once the ``ShellPresentedSheet`` that held it back has gone.
    func presentedSheetClosed() {
        reportPresentedSheetClosed()
        let change = changeAfterPresentedSheet
        changeAfterPresentedSheet = nil
        switch change {
        case .opens: settingsSheetShown = true
        case .closes:
            settingsSheetShown = false
            catalogReplacesSettings = false
        case nil:
            guard !isCompact, settingsSheetShown else { return }
            settingsSheetShown = false
            tab = .settings
        }
    }

    /// The tab to save as the scene's, given the one saved now: a saved Settings while the catalog
    /// replaces it, so a wider window opens on Settings again, and otherwise the tab shown.
    func tabToSave(saved: Destination) -> Destination {
        catalogReplacesSettings && saved == .settings && tab == .catalog ? saved : tab
    }

    /// Whether the window shows the compact shell. Until the place knows the window's size, as on
    /// the first frame, the window's own size class says.
    func showsCompactShell(windowIsCompact: Bool) -> Bool {
        knowsSize ? isCompact : windowIsCompact
    }

    /// Takes the tab a scene saved. A compact window has no Settings tab, so a saved Settings
    /// opens the catalog rather than the sheet nobody asked for.
    func restore(tab saved: Destination, compact: Bool) {
        knowsSize = true
        isCompact = compact
        guard restoresTab else { return }
        catalogReplacesSettings = compact && saved == .settings
        tab = catalogReplacesSettings ? .catalog : saved
    }

    /// Rebuilds the Settings sheet's stack from the iPad detail column's page as the window
    /// narrows, since the iPad shell never pushes or pops that stack. Carries the page on show
    /// to the compact shell. A window narrowed on the
    /// Settings tab, which a compact window lacks, keeps Settings up in the sheet over the catalog.
    func narrowed() {
        carry()
        knowsSize = true
        isCompact = true
        settingsPath = settingsPage.map { NavigationPath([$0]) } ?? NavigationPath()
        if tab == .settings {
            catalogReplacesSettings = true
            tab = .catalog
            if presented?.host == .window { changeAfterPresentedSheet = .opens } else { showSettings() }
        }
    }

    /// Hands the page on show, and a selection of recordings, to the shell built for the new width.
    private func carry() {
        carriedSelection = recordingsMap.selection.isActive ? recordingsMap.selection : nil
        carriedPage = shownPage
        handingOver = shownPage
        shownPage?.handOver()
    }

    /// Moves Settings from the sheet to its tab as the window widens, since only a compact window
    /// shows it as a sheet. Carries the page on show to the regular shell.
    ///
    /// A ``ShellPresentedSheet`` over that sheet keeps it up until ``presentedSheetClosed()``.
    func widened() {
        // The writes to the tabs' paths below are not the person going elsewhere.
        let change = changeAfterPresentedSheet
        defer { changeAfterPresentedSheet = change == .closes ? .closes : nil }
        carry()
        knowsSize = true
        isCompact = false
        // The split view has no place for a tune over a page, so narrowing never brings one back.
        for destination in tabPaths.keys where !pushesPages(in: destination) {
            tabPaths[destination]?.pageTune = nil
        }
        catalogReplacesSettings = false
        if change == .opens { tab = .settings }
        guard settingsSheetShown, presented?.host != .settingsSheet else { return }
        settingsSheetShown = false
        tab = .settings
    }

    /// Shows `destination`'s row in the Mac sidebar. The Lists root and Settings, which the Mac
    /// keeps in its own window, have no row, so they fall back to the catalog.
    func showSidebarRoot(_ destination: Destination) {
        sidebar =
            switch destination {
            case .catalog, .lists, .settings: .catalog
            case .recordings: .recordings
            case .tuner: .tuner
            }
    }

    /// The Lists tab's stack: the open list, or nothing pushed.
    var listPath: [ListRoute] {
        get { tabList.map { [ListRoute(id: $0)] } ?? [] }
        set { tabList = newValue.last?.id }
    }
}

/// A request for a recording's page: the tab it opens on, nil for Listen, and where it
/// was asked for.
struct PageOpen: Equatable {
    let recordingID: String
    let tab: RecordingPageTab?
    let source: ActionSource
    /// Tells two requests for the same page apart.
    let id = UUID()
}

/// What a tab, or the Mac detail column, has open over its own screen, each part belonging to the
/// one before it: a tune, a recording page opened over it, and the tune a compact window pushes
/// over that page, so Back returns to the page. Another tune closes the page, and another page
/// closes the tune pushed over it.
struct PagePath: Equatable {
    var tune: String? {
        didSet { if tune != oldValue { recording = nil } }
    }
    var recording: String? {
        didSet { if recording != oldValue { pageTune = nil } }
    }
    var pageTune: String?

    /// What a detail column shows of the path.
    var detail: DetailPage {
        if let recording { return .recording(recording) }
        return tune.map(DetailPage.tune) ?? .placeholder
    }

    /// The detail column's tune as a list sees it: none while a recording page covers it, so no
    /// row shows as open and a press on the covered tune still writes.
    var listedTune: String? { detail.tuneID }

    /// A list's write of the detail column's tune. Any tune closes the recording page, the covered
    /// one included; a clear while a page shows leaves the tune under it.
    mutating func setListedTune(_ tuneID: String?) {
        if let tuneID {
            recording = nil
            tune = tuneID
        } else if recording == nil {
            tune = nil
        }
    }
}

/// What a detail column shows: the recording page opened there, which covers the tune under it,
/// otherwise the tune, otherwise the placeholder. What the player has loaded never decides it.
enum DetailPage: Equatable {
    case recording(String)
    case tune(String)
    case placeholder

    /// The tune on show, nil while a recording page covers it.
    var tuneID: String? {
        if case .tune(let id) = self { id } else { nil }
    }
}

/// A list pushed on the iPhone and iPad Lists tab.
struct ListRoute: Hashable {
    let id: String
}
