import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneDesign
import SwiftUI

/// Something a menu command does, published by the screen or shell that can do it. A command
/// whose action no focused view publishes is disabled.
///
/// Two actions are equal when they share an identity, so a publisher that makes the same action
/// again on its next pass leaves the menu bar as it is.
public struct MenuAction: Equatable {
    private let id: AnyHashable
    private let perform: @MainActor () -> Void

    /// An action equal to none made apart from it.
    public init(_ perform: @escaping @MainActor () -> Void) {
        self.init(id: UUID(), perform)
    }

    /// - Parameter id: The same for two actions only when they do the same thing: it carries
    ///   every value `perform` captures that can differ from one pass to the next.
    public init(id: some Hashable, _ perform: @escaping @MainActor () -> Void) {
        self.id = AnyHashable(id)
        self.perform = perform
    }

    public static func == (lhs: MenuAction, rhs: MenuAction) -> Bool {
        lhs.id == rhs.id
    }

    @MainActor public func callAsFunction() {
        perform()
    }
}

/// The identities of the shell's own menu actions, each carrying the objects its action captures,
/// so the same action made on another pass compares equal and a changed one does not. An action
/// that acts on its own window carries that window, so another window's equal-looking action is
/// never taken for it when focus moves.
enum ShellActionID: Hashable {
    case playPause(ObjectIdentifier)
    case skipBack(ObjectIdentifier)
    case skipForward(ObjectIdentifier)
    case goToRecording(player: ObjectIdentifier, window: UUID)
    case closePlayer(player: ObjectIdentifier, playback: ObjectIdentifier?)
    case nextTune(ObjectIdentifier?)
    case previousTune(ObjectIdentifier?)
    case show(Destination, window: UUID)
    case openCatalogRoot
    case record(
        store: ObjectIdentifier, recorders: ObjectIdentifier, player: ObjectIdentifier, playback: ObjectIdentifier?,
        window: UUID, source: ActionSource)
    case syncNow(ObjectIdentifier)
    case newTune(catalog: ObjectIdentifier?, window: UUID?)
    case newList(window: UUID?)
    case zoomIn(ObjectIdentifier)
    case zoomOut(ObjectIdentifier)
}

/// The names of the app's menu commands.
public enum MenuCommand {
    public static let newTune = "New Tune…"
    public static let newList = SidebarItem.newList
    public static let syncNow = "Sync Now"
    public static let find = "Find"
    /// The menu of player commands, named as in Music.
    public static let controls = "Controls"
    public static let goToRecording = "Go to Recording"
    /// The View menu's choice of how the screen on show is sorted.
    public static let sortBy = "Sort By"
    /// The View menu's choice of list or map for the recordings.
    public static let showRecordingsAs = RecordingsMapText.showAs
    public static let zoomIn = ZoomControl.zoomIn
    public static let zoomOut = ZoomControl.zoomOut
    /// The View menu's way into the showing column's selection.
    public static let selectTunes = "Select Tunes"
    public static let selectRecordings = RecordingsListText.selectRecordings
    public static let skipBack = RecordingPlayerText.skipBack(AudioPlayer.skipInterval)
    public static let skipForward = RecordingPlayerText.skipForward(AudioPlayer.skipInterval)
}

/// The View menu's way into the showing column's selection: the item's words, which name what
/// the column selects, and its action, nil while the column cannot enter a selection.
public struct SelectMenuAction: Equatable {
    public let title: String
    public let action: MenuAction?

    public init(title: String, action: MenuAction?) {
        self.title = title
        self.action = action
    }

    /// The item a column publishes: named for what it selects while it shows, also while the
    /// item is disabled, so it never names another column's rows. Nil while it is not shown.
    static func column(
        _ title: String, isShown: Bool, sheetsOpen: Bool, selecting: Bool, hasRows: Bool, action: MenuAction
    ) -> SelectMenuAction? {
        guard isShown else { return nil }
        let canSelect = MenuCommandAvailability.select(
            isShown: true, sheetsOpen: sheetsOpen, selecting: selecting, hasRows: hasRows)
        return SelectMenuAction(title: title, action: canSelect ? action : nil)
    }
}

/// The View menu's zoom of the map of recordings, a step at a time.
public struct MapZoomActions: Equatable {
    public let zoomIn: MenuAction
    public let zoomOut: MenuAction

    @MainActor init(_ map: RecordingsMapModel) {
        zoomIn = MenuAction(id: ShellActionID.zoomIn(ObjectIdentifier(map))) { map.zoom(by: 1) }
        zoomOut = MenuAction(id: ShellActionID.zoomOut(ObjectIdentifier(map))) { map.zoom(by: -1) }
    }
}

extension FocusedValues {
    /// Whether the lock screen covers the window, which disables every command that acts on it.
    /// Published by the app lock's cover on iPhone and iPad.
    @Entry public var isAppLocked: Bool?
    /// Opens the new-tune draft. Published by the shell.
    @Entry public var newTuneAction: MenuAction?
    /// Starts making a list. Published by the shell.
    @Entry public var newListAction: MenuAction?
    /// Opens the record sheet. Published by the shell.
    @Entry public var recordAction: MenuAction?
    /// Runs a sync now. Published by the shell while a store is open.
    @Entry public var syncNowAction: MenuAction?
    /// Focuses the search field of the screen or sheet that has one.
    @Entry public var findAction: MenuAction?
    /// Plays or pauses the loaded item. Published by the shell while something it can play is
    /// loaded.
    @Entry public var playPauseAction: MenuAction?
    /// Whether the loaded item plays now, which names the play and pause command.
    @Entry public var isPlaying: Bool?
    /// Skips the loaded item back. Published by the shell with ``playPauseAction``.
    @Entry public var skipBackAction: MenuAction?
    /// Skips the loaded item forward. Published by the shell with ``playPauseAction``.
    @Entry public var skipForwardAction: MenuAction?
    /// Plays the playing list's next tune. Published by the shell while a list plays.
    @Entry public var nextTuneAction: MenuAction?
    /// Plays the playing list's previous tune. Published by the shell with ``nextTuneAction``.
    @Entry public var previousTuneAction: MenuAction?
    /// Opens the loaded recording's page. Published by the shell while a recording is loaded.
    @Entry public var goToRecordingAction: MenuAction?
    /// Unloads the player. Published by the shell while something is loaded, or while a
    /// playlist's end message shows.
    @Entry public var closePlayerAction: MenuAction?
    /// Shows the catalog. Published by the shell.
    @Entry public var showCatalogAction: MenuAction?
    /// Shows the recordings. Published by the shell.
    @Entry public var showRecordingsAction: MenuAction?
    /// How the recordings are sorted. Published by the recordings screen while it shows.
    @Entry public var recordingsSort: Binding<RecordingSortChoice>?
    /// How the recordings show, as a list or on a map. Published by the recordings screen while it
    /// shows, where it has both.
    @Entry public var recordingsView: Binding<RecordingsViewChoice>?
    /// Zooms the map of recordings. Published by the map while nothing covers it.
    @Entry public var mapZoom: MapZoomActions?
    /// Enters the showing column's selection, under the item's name for what it selects.
    /// Published on the Mac by the catalog, a list, and the recordings while they have rows to
    /// select.
    @Entry public var selectAction: SelectMenuAction?
    /// How the catalog is sorted. Published by the catalog screen while it shows.
    @Entry public var catalogSort: Binding<CatalogSortChoice>?
}
