import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneRecording
import CrosstuneStore
import SwiftUI

extension EnvironmentValues {
    /// The signed-in musician's catalog, which every screen reads. Nil outside the shell.
    @Entry public var store: CrosstuneStore?
    /// The writes a screen makes against ``store``. Nil outside the shell.
    @Entry public var commands: CrosstuneCommands.Commands?
    /// The kind of search for a recording's place, made once for each location editor so two
    /// windows never share one. Nil where nothing can search, which offers no search.
    @Entry public var placeSearch: (any PlaceSearching.Type)?
    /// The kind of search for the venues near a recording, made once for each location editor.
    /// Nil where nothing can search, which leaves Nearby out.
    @Entry public var nearbySearch: (any NearbySearch.Type)?
    /// Whether the app may read where the device is, which the place search, Settings, and the
    /// record sheet tell the musician about. Nil where nothing reads it, which says nothing.
    @Entry public var locationAccess: LocationAccess?
    /// Where the device is, which the location editor reads for Use current location and to
    /// center a search for a recording with no place. Nil where nothing reads it, which leaves
    /// Use current location inert.
    @Entry public var locationProvider: (any LocationProvider)?
    /// The tune the split view's detail column shows, by id. Nil on iPhone, where a screen
    /// pushes the tune onto its own stack instead.
    @Entry public var detailTune: ShellValue<String?>?
    /// The tune a screen pushed on iPhone, as the pushed page sees it, so a new-tune draft can
    /// hand its place to the tune it makes. Nil outside a pushed tune page.
    @Entry var pushedTune: Binding<String?>?
    /// Whether a screen sits in either column of the iPad shell's split.
    @Entry var inPadSplit = false
    /// What a tab pushes on iPhone over its own screen: a tune, a recording page, and a tune over
    /// that page. Kept by the shell, so a switch to the split view shows the tune and page in the
    /// detail column and a switch back pushes them again. Nil in the split view and on a screen
    /// pushed over the tab's own.
    @Entry var stackPath: ShellValue<PagePath>?
    /// The recording page the detail column shows on Mac and iPad, by id, which the recordings
    /// list reads as its open row. Nil elsewhere.
    @Entry var detailRecording: ShellValue<String?>?
    /// Pushes a list onto the Lists tab's stack through the shell's place, which keeps the open
    /// list. Nil outside the Lists tab.
    @Entry var openList: IDOpener?
    /// The row a column's list keeps at its top, by id, nil at the very top. The iPad shell keeps
    /// one per destination, so every tab that shows that destination opens at the same place
    /// after a form change. Nil elsewhere.
    @Entry var scrollAnchor: ShellValue<String?>?
    /// Told when a row marked with ``SwiftUI/View/scrollAnchorRow(_:)`` comes into or out of view.
    @Entry var scrollRowVisibility: ScrollRowVisibility?
    /// Shows the Catalog at its root in this window, as from a stats value. Nil outside the
    /// shell, as in the Mac Settings window, which cannot switch the main window's destination.
    @Entry var openCatalogRoot: MenuAction?
    /// Opens a tune where this window shows tunes. Nil outside the shell.
    @Entry var openTune: IDOpener?
    /// Opens a list where this window shows lists, from any screen or sheet, unlike
    /// ``openList``, which only the Lists tab's own screens have. Nil outside the shell.
    @Entry var openListFromAnywhere: IDOpener?
    /// Opens a recording's page in this window, and holds the request until the page reports it.
    /// Nil outside the shell.
    @Entry var openRecordingPage: RecordingPageOpener?
    /// Whether the window is an iPhone's held sideways, where a screen has little height.
    @Entry var phoneIsSideways = false
    /// The map the Recordings screen offers. Nil leaves out the List and Map choice.
    @Entry var recordingsMap: RecordingsScreenMap?
    /// The counts beside the catalog's status choices, read once for the window and shared by
    /// every screen that shows them. Nil outside the shell.
    @Entry var catalogCounts: LiveQuery<CatalogCounts?>?
    /// Where the player's bar marks its item as the source the full player zooms out of. Nil
    /// where the full player slides up instead.
    @Entry var playerZoom: Namespace.ID?
    /// This window's identity for the shared player, so only the window that asks for the
    /// player in full shows it. Nil outside the shell.
    @Entry var playerWindow: UUID?
}

/// A value the shell keeps that a screen reads and writes, such as the tune in the detail column.
/// The shell makes each one once, and every read goes through the shell's observable place, so
/// the environment holding it stays the same from one shell pass to the next and only a screen
/// that reads the value redraws when it changes. A binding the shell built on each pass would
/// differ every time and redraw every screen under it.
@MainActor
public final class ShellValue<Value> {
    private let read: @MainActor () -> Value
    private let write: @MainActor (Value) -> Void

    public init(get: @escaping @MainActor () -> Value, set: @escaping @MainActor (Value) -> Void) {
        read = get
        write = set
    }

    public var value: Value {
        get { read() }
        set { write(newValue) }
    }

    /// ``value`` as a binding.
    var binding: Binding<Value> {
        Binding {
            self.value
        } set: {
            self.value = $0
        }
    }
}

/// Opens a tune or a list by its id, through the shell. Two openers are equal when they share
/// an identity, so the shell making it again on its next pass redraws nothing.
struct IDOpener: Equatable {
    private let id: AnyHashable
    private let open: @MainActor (_ id: String) -> Void

    init(id: some Hashable, open: @escaping @MainActor (_ id: String) -> Void) {
        self.id = AnyHashable(id)
        self.open = open
    }

    static func == (lhs: IDOpener, rhs: IDOpener) -> Bool {
        lhs.id == rhs.id
    }

    @MainActor func callAsFunction(_ id: String) {
        open(id)
    }
}

extension IDOpener {
    /// Opens a list on the Lists tab's stack through `place`, which keeps the open list.
    static func listOpener(_ place: ShellPlace) -> IDOpener {
        IDOpener(id: ObjectIdentifier(place)) { [place] in place.tabList = $0 }
    }
}

/// Opens a recording's page in one window through its shell's place, which holds the request
/// until the page reports it opened, and keeps what the page shows when a change of width
/// builds it again. Two openers are equal when they share a place, so the shell
/// making it again on its next pass redraws nothing.
struct RecordingPageOpener: Equatable {
    private let place: ShellPlace
    private let open: @MainActor (_ id: String, _ tab: RecordingPageTab?, _ source: ActionSource) -> Void

    init(
        place: ShellPlace,
        open: @escaping @MainActor (_ id: String, _ tab: RecordingPageTab?, _ source: ActionSource) -> Void
    ) {
        self.place = place
        self.open = open
    }

    static func == (lhs: RecordingPageOpener, rhs: RecordingPageOpener) -> Bool {
        lhs.place === rhs.place
    }

    /// Opens recording `id`'s page on `tab`, or on Listen when nil, leaving playback as
    /// it is. `source` is where the page was asked for.
    @MainActor func callAsFunction(_ id: String, tab: RecordingPageTab? = nil, source: ActionSource) {
        open(id, tab, source)
    }

    /// The last request for a page, until that page takes it.
    @MainActor var unreported: PageOpen? { place.unreportedOpen }

    /// Takes the request for recording `id`'s page still to report, once.
    @MainActor func takeUnreported(of id: String) -> PageOpen? {
        place.takeUnreportedOpen(of: id)
    }

    /// Registers `page` as the one on show; see ``ShellPlace/pageShown(_:)``.
    @MainActor func pageShown(_ page: RecordingPageModel) {
        place.pageShown(page)
    }

    /// `page` has left.
    @MainActor func pageLeft(_ page: RecordingPageModel) {
        place.pageLeft(page)
    }

    /// Whether `page` waits for the shell built for a new width to take it over.
    @MainActor func carries(_ page: RecordingPageModel) -> Bool {
        place.carries(page)
    }

    /// The page for recording `id` that a change of width is carrying to the new shell, once.
    @MainActor func takeCarriedPage(of id: String) -> RecordingPageModel? {
        place.takeCarriedPage(of: id)
    }
}

extension RecordingPageOpener {
    /// Opens pages through `place`. `player` keeps where each was asked for, which the page's
    /// practice visit reports.
    static func shell(_ place: ShellPlace, player: PlayerModel) -> RecordingPageOpener {
        RecordingPageOpener(place: place) { [place, player] id, tab, source in
            player.pageSource = source
            place.openRecordingPage(id, tab: tab, source: source)
        }
    }
}

/// The map the Recordings screen offers in one window, through its shell's place, and what draws it.
struct RecordingsScreenMap: Equatable {
    enum Drawer {
        /// The Recordings screen itself, in place of its list, or at the right of it on a phone held
        /// sideways. Only where the screen is the whole column.
        case screen
        /// The detail column. The list then stays, and an open place's recordings take its place.
        case detailColumn
    }

    private let place: ShellPlace
    let drawer: Drawer

    init(_ place: ShellPlace, drawnBy drawer: Drawer) {
        self.place = place
        self.drawer = drawer
    }

    static func == (lhs: RecordingsScreenMap, rhs: RecordingsScreenMap) -> Bool {
        lhs.place === rhs.place && lhs.drawer == rhs.drawer
    }

    @MainActor var model: RecordingsMapModel { place.recordingsMap }

    /// The choice of list or map, for a control that sets it.
    @MainActor var chosenView: Binding<RecordingsViewChoice> { Bindable(place).recordingsView }

    /// The selection that a change of width is carrying to the new shell, once.
    @MainActor func takeCarriedSelection() -> TuneSelection? {
        place.takeCarriedSelection()
    }
}

/// Told when a row comes into or out of view, by the row's id.
struct ScrollRowVisibility {
    private let report: @MainActor (String, Bool) -> Void

    init(_ report: @escaping @MainActor (String, Bool) -> Void) {
        self.report = report
    }

    @MainActor func callAsFunction(_ id: String, _ isVisible: Bool) {
        report(id, isVisible)
    }
}

extension View {
    /// Keeps this list at the shell's ``EnvironmentValues/scrollAnchor``, where there is one.
    /// `rows` are the ids of its rows in order, each marked with ``scrollAnchorRow(_:)``.
    func keepsScrollAnchor(rows: [String]) -> some View {
        modifier(KeepsScrollAnchor(rows: rows))
    }

    /// Marks this row as one a list can keep at its top, by the id its `ForEach` gives it.
    func scrollAnchorRow(_ id: String) -> some View {
        modifier(ScrollAnchorRow(id: id))
    }
}

private struct ScrollAnchorRow: ViewModifier {
    let id: String

    @Environment(\.scrollRowVisibility) private var report

    func body(content: Content) -> some View {
        content.onScrollVisibilityChange(threshold: 0.5) { report?(id, $0) }
    }
}

/// A list reports no scroll position of its own, so the anchor is the first of its rows in view,
/// and coming back scrolls that row to the top.
private struct KeepsScrollAnchor: ViewModifier {
    let rows: [String]

    @Environment(\.scrollAnchor) private var anchor

    func body(content: Content) -> some View {
        if let anchor {
            Kept(content: content, rows: rows, anchor: anchor)
        } else {
            content
        }
    }

    private struct Kept: View {
        let content: Content
        let rows: [String]
        let anchor: ShellValue<String?>
        @State private var visible: VisibleRows
        /// Made once with `visible`, so the rows' environment does not change on every pass.
        @State private var report: ScrollRowVisibility
        /// Only the list on show writes its place: another tab's copy of it lays out too.
        @State private var isShown = false

        init(content: Content, rows: [String], anchor: ShellValue<String?>) {
            self.content = content
            self.rows = rows
            self.anchor = anchor
            let visible = VisibleRows()
            _visible = State(initialValue: visible)
            _report = State(
                initialValue: ScrollRowVisibility { id, isVisible in
                    if isVisible { visible.ids.insert(id) } else { visible.ids.remove(id) }
                })
        }

        var body: some View {
            ScrollViewReader { proxy in
                content
                    .environment(\.scrollRowVisibility, report)
                    .onChange(of: visible.ids) {
                        guard isShown else { return }
                        let top = rows.first(where: visible.ids.contains)
                        // The first row in view at the very top leaves the header rows above it showing.
                        anchor.value = top == rows.first ? nil : top
                    }
                    .onAppear {
                        if let row = anchor.value { proxy.scrollTo(row, anchor: .top) }
                        isShown = true
                    }
                    .onDisappear { isShown = false }
            }
        }
    }
}

/// The rows in view, a reference so the one reporter made for a list keeps writing to it.
@MainActor @Observable
private final class VisibleRows {
    var ids: Set<String> = []
}
