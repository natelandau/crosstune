import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import Foundation
import Observation
import SwiftUI
import os

/// Words Up Next shows.
public enum UpNextText {
    public static let upNext = "Up Next"
    public static let nowPlaying = "Now Playing"
}

/// What the playing list or tune page plays now, and what it plays after that. A list with
/// shuffle off shows the list itself from the playing tune on, and edits it: a reorder or a
/// removal here changes the list. A shuffled list shows its play order, and a tune page its
/// sources in page order, both read-only, since the list or the tune page owns that order.
@MainActor
@Observable
final class UpNextModel {
    struct Item: Identifiable, Hashable {
        enum Content: Hashable {
            case tune(ListEntry)
            case recording(TuneRecording, tuneTitle: String)
            case link(RecordingLink)
            /// The playing item under the title the player shows, once its source no longer
            /// holds it.
            case playing(title: String)
        }

        let key: QueueKey
        let content: Content
        /// Whether the queue passes over it at its turn, since it cannot play now.
        let isPassedOver: Bool

        var id: QueueKey { key }
    }

    let source: QueueSource
    private let playback: PlaybackQueue
    private let list: ListModel?
    private let tune: LiveQuery<TuneDetail?>?
    /// The playing item's row as its source last held it, kept while its source drops it and it
    /// plays on.
    @ObservationIgnored private var lastNowPlaying: Item?
    @ObservationIgnored private var rememberingNowPlaying: Task<Void, Never>?
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "up-next")

    init(playback: PlaybackQueue, source: QueueSource, store: CrosstuneStore, analytics: AnalyticsClient = .noop) {
        self.playback = playback
        self.source = source
        switch source {
        case .list(let id):
            // The queue already follows the list, so the list is not read a second time.
            list = ListModel(
                store: store, listID: id,
                contents: { [playback] in playback.listID == id ? playback.followedList : nil },
                analytics: analytics, editSource: .player)
            tune = nil
        case .tune(let id):
            list = nil
            let settings = settingsID(clerkUserID: store.userID)
            tune = LiveQuery(store, initial: nil) { db in
                try TuneDetail.fetch(db, tuneID: id, settingsID: settings)
            }
        }
        let held = Observations { [weak self] in self?.heldNowPlaying }
        rememberingNowPlaying = Task { [weak self] in
            for await item in held {
                guard let self else { return }
                if let item { lastNowPlaying = item }
            }
        }
    }

    isolated deinit {
        rememberingNowPlaying?.cancel()
    }

    /// Whether the rows reorder and remove: only for a list playing with shuffle off.
    var isEditable: Bool { list != nil && !playback.isShuffled }
    /// The instruments the musician plays, whose tunings a tune's row names.
    var instruments: Set<String> { list?.instruments ?? [] }
    /// The last failed reorder or removal, cleared by the next.
    var failure: String? { list?.failure }
    /// The last reorder, for a screen reader to say where the tune landed.
    var announcement: ListModel.Announcement? { list?.announcement }

    /// The item playing, nil until its source is read or once another source plays. An item its
    /// source has dropped keeps its row while it plays on, or shows under the player's title.
    var nowPlaying: Item? {
        guard isPlaying, let current = playback.currentKey else { return nil }
        if let held = heldNowPlaying { return held }
        if let lastNowPlaying, lastNowPlaying.key == current { return lastNowPlaying }
        guard isSourceRead, let title = playback.title else { return nil }
        return Item(key: current, content: .playing(title: title), isPassedOver: false)
    }

    /// The playing item as its source holds it now; nil once the source drops it.
    private var heldNowPlaying: Item? {
        guard isPlaying, let current = playback.currentKey else { return nil }
        return item(current, isPassedOver: false)
    }

    /// The items after the playing one.
    var upcoming: [Item] {
        guard isPlaying else { return [] }
        let keys = Self.upcomingKeys(
            source: sourceKeys, ahead: playback.upcomingKeys, current: playback.currentKey,
            shuffled: playback.isShuffled)
        return items(keys, passingOver: Set(keys).subtracting(playback.playableKeys))
    }

    /// What Up Next lists after `current`. Shuffled, the play order `ahead`. Otherwise the
    /// source's own order from after `current`, which also holds the items the queue passes
    /// over; for a `current` the source has dropped, from the first item `ahead` that it holds.
    nonisolated static func upcomingKeys(
        source: [QueueKey], ahead: [QueueKey], current: QueueKey?, shuffled: Bool
    ) -> [QueueKey] {
        if shuffled { return ahead }
        if let current, let at = source.firstIndex(of: current) { return Array(source[(at + 1)...]) }
        guard let next = ahead.first(where: source.contains), let at = source.firstIndex(of: next) else { return [] }
        return Array(source[at...])
    }

    /// Moves a row as SwiftUI's `onMove` reports a drag.
    func move(fromOffsets offsets: IndexSet, toOffset offset: Int) {
        guard offsets.count == 1, let from = offsets.first else { return }
        move(from: from, to: MovePlace.dropTarget(from: from, offset: offset))
    }

    /// Sends a row where its move menu says, among the rows shown when it is chosen.
    func move(_ item: Item, to place: MovePlace) {
        let keys = upcoming.map(\.key)
        guard let at = keys.firstIndex(of: item.key) else { return }
        move(from: at, to: place.destination(from: at, count: keys.count))
    }

    /// Takes a tune out of the playing list.
    func remove(_ item: Item) async {
        guard isEditable, let list, case .tune(let entry) = item.content else { return }
        await list.remove(entry)
    }

    /// Plays `item` now.
    func jump(to item: Item) async {
        guard isPlaying, !item.isPassedOver else { return }
        // False only for an item with nothing to play now, which the queue passes over anyway.
        _ = await playback.jump(to: item.key)
    }

    /// Whether the queue still plays this model's source; another source gets a model of its own.
    private var isPlaying: Bool { playback.source == source }

    /// Whether the source has been read, so an item missing from it is gone rather than unread.
    private var isSourceRead: Bool {
        if let list { return list.list != nil }
        return tune?.value != nil
    }

    /// Every item of the source, in its own order.
    private var sourceKeys: [QueueKey] {
        if let list { return list.rows.map(\.tune.id) }
        return tune?.value.map(TunePageSources.keys) ?? []
    }

    /// Moves the row at `from` to where the row at `to` is, among the upcoming rows, which are
    /// the end of the list. A screen reader hears the place among the upcoming rows.
    private func move(from: Int, to: Int) {
        guard isEditable, let list else { return }
        let rows = list.rows
        let shown = upcoming.map(\.key)
        let start = rows.count - shown.count
        guard start >= 0, rows[start...].map(\.tune.id) == shown else {
            Self.logger.error(
                "Up Next's \(shown.count, privacy: .public) rows are not the end of the list's \(rows.count, privacy: .public) rows, so the move was dropped"
            )
            return
        }
        list.move(
            from: start + from, to: start + to,
            spokenPlace: ListModel.SpokenPlace(position: to + 1, count: shown.count))
    }

    /// The rows for `keys` whose source has been read, in order.
    private func items(_ keys: [QueueKey], passingOver passedOver: Set<QueueKey>) -> [Item] {
        keys.compactMap { item($0, isPassedOver: passedOver.contains($0)) }
    }

    /// The row for `key`, or nil until its source is read or once the source drops it.
    private func item(_ key: QueueKey, isPassedOver: Bool) -> Item? {
        let content: Item.Content?
        if list != nil {
            content = playback.followedEntries[key].map { .tune($0) }
        } else if let detail = tune?.value {
            content =
                switch TuneSourceKey(key) {
                case .recording(let id)?:
                    detail.recordings.first { $0.id == id }.map { .recording($0, tuneTitle: detail.tune.title) }
                case .link(let id)?: detail.links.first { $0.id == id }.map { .link($0) }
                case nil: nil
                }
        } else {
            content = nil
        }
        return content.map { Item(key: key, content: $0, isPassedOver: isPassedOver) }
    }
}

/// Up Next for the playing list or tune page: Now Playing, then what plays after it, under an
/// optional `header` in one scrolling list, so a column with more above Up Next scrolls as one,
/// whatever the text size or the window's height. A tap on a row plays it. A list with shuffle
/// off reorders by dragging a row, and removes a tune with a swipe or the row's menu. The phone
/// shows it in a sheet; a regular-width window embeds it. `showsItems` false shows the header
/// alone, as plain scrolling content, so a column that offers Up Next only for some sources keeps
/// its header's views as the source changes.
struct UpNext<Header: View>: View {
    let playback: PlaybackQueue
    var showsItems = true
    let header: Header?

    @Environment(\.store) private var store
    @Environment(\.analytics) private var analytics
    @State private var model: UpNextModel?

    init(playback: PlaybackQueue, showsItems: Bool = true, @ViewBuilder header: () -> Header) {
        self.playback = playback
        self.showsItems = showsItems
        self.header = header()
    }

    var body: some View {
        // Loading is silence: the header shows alone until the rows are read.
        UpNextList(
            model: showsItems && model?.source == playback.source ? model : nil, header: header,
            headerFillsRow: !showsItems
        )
        .task(id: playback.source) {
            guard let store, let source = playback.source else {
                model = nil
                return
            }
            model = UpNextModel(playback: playback, source: source, store: store, analytics: analytics)
        }
    }
}

extension UpNext where Header == Never {
    /// Up Next with no header.
    init(playback: PlaybackQueue) {
        self.playback = playback
        header = nil
    }
}

private struct UpNextList<Header: View>: View {
    let model: UpNextModel?
    let header: Header?
    /// Whether the header takes the row's full width, as it would in a scroll view.
    var headerFillsRow = false

    var body: some View {
        List {
            if let header {
                Section {
                    header
                        .plainListRow()
                        .listRowInsets(headerFillsRow ? EdgeInsets() : nil)
                }
            }
            if let model { UpNextSections(model: model) }
        }
        .listStyle(.plain)
        .pageBackground()
        #if os(iOS)
            .swipeGroup()
            .fadesPushedHeadings()
        #endif
        .onChange(of: model?.announcement) { _, announcement in
            if let announcement { AccessibilityNotification.Announcement(announcement.text).post() }
        }
    }
}

/// Now Playing, then the items after it.
private struct UpNextSections: View {
    let model: UpNextModel

    var body: some View {
        let upcoming = model.upcoming
        let isEditable = model.isEditable
        let reorder: ((IndexSet, Int) -> Void)? = isEditable ? { model.move(fromOffsets: $0, toOffset: $1) } : nil
        if let nowPlaying = model.nowPlaying {
            Section {
                UpNextRow(item: nowPlaying, instruments: model.instruments, isEditable: false)
                    .listItemRow()
                    .playingRowBackground(isPlaying: true)
            } header: {
                Text(UpNextText.nowPlaying)
                    #if os(iOS)
                        .fadesWhenPushed()
                    #endif
            }
        }
        Section {
            if let failure = model.failure {
                FailureText(failure)
                    .plainListRow()
            }
            ForEach(upcoming.enumerated(), id: \.element.id) { index, item in
                UpcomingRow(
                    model: model, item: item, moves: MovePlace.places(at: index, count: upcoming.count),
                    isEditable: isEditable)
            }
            .onMove(perform: reorder)
        } header: {
            if !upcoming.isEmpty { Text(UpNextText.upNext) }
        }
    }
}

/// An item after the playing one, which a tap plays, and which a list with shuffle off moves
/// and removes.
private struct UpcomingRow: View {
    let model: UpNextModel
    let item: UpNextModel.Item
    let moves: [MovePlace]
    let isEditable: Bool

    var body: some View {
        UpNextRow(item: item, instruments: model.instruments, isEditable: isEditable) {
            Task { await model.jump(to: item) }
        }
        .listItemRow()
        .playingRowBackground(isPlaying: false)
        // A read-only row offers neither, as a selecting row does.
        .selectableRowActions(id: item.id, isSelecting: !isEditable) {
            RowSwipeAction(.removeFromList, perform: remove)
        } menu: {
            MoveSubmenu(places: moves) { model.move(item, to: $0) }
            RowMenuButton(.removeFromList, perform: remove)
        }
        .moveAccessibilityActions(reorderable: isEditable, places: moves) { model.move(item, to: $0) }
        .moveDisabled(!isEditable)
    }

    private func remove() {
        Task { await model.remove(item) }
    }
}

/// One item: a list's tune as every tune row shows it, or a tune page's recording or link as
/// its media row shows it. With `onPlay` the row plays the item; one the queue passes over
/// fades and says why instead. `isEditable` shows the drag handle.
private struct UpNextRow: View {
    let item: UpNextModel.Item
    let instruments: Set<String>
    let isEditable: Bool
    var onPlay: (() -> Void)?

    var body: some View {
        HStack {
            UpNextRowContent(item: item, instruments: instruments, play: item.isPassedOver ? nil : onPlay)
            if isEditable {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.textSecondary)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The row an item's kind draws, which `play` plays when given.
private struct UpNextRowContent: View {
    let item: UpNextModel.Item
    let instruments: Set<String>
    let play: (() -> Void)?

    /// Why a passed-over item does not play.
    private var notice: String? {
        item.isPassedOver ? ListRowText.notPlayable : nil
    }

    var body: some View {
        switch item.content {
        case .tune(let entry):
            let row = TuneRow(
                tune: entry.tune, userTune: entry.userTune, instruments: instruments, note: notice,
                dimmed: item.isPassedOver
            )
            .foregroundStyle(.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Always a button, so the row keeps its identity as the item becomes playable or not.
            // One that cannot play takes no press and is not read as a button; it is not
            // disabled, which would fade it a second time.
            Button(action: play ?? {}) { row.contentShape(.rect) }
                // The automatic style takes the list's row highlight.
                .buttonStyle(.automatic)
                .allowsHitTesting(play != nil)
                .accessibilityRemoveTraits(play == nil ? .isButton : [])
        case .recording(let entry, let tuneTitle):
            let shown = RecordingRowContent(
                recording: entry.recording, file: entry.file, uploadLimits: nil, tuneTitle: tuneTitle,
                tuneNamedAbove: true)
            MediaRow(
                glyph: .none, title: shown.title, secondLine: .parts(shown.metaParts),
                open: play, notice: notice, dimmed: item.isPassedOver)
        case .link(let link):
            MediaRow(
                glyph: .none, title: LinkText.title(link), secondLine: .text(LinkText.providerLabel(link.provider)),
                open: play, notice: notice, dimmed: item.isPassedOver)
        case .playing(let title):
            MediaRow(glyph: .none, title: title, secondLine: nil, open: play)
        }
    }
}

#if os(iOS)
    /// Up Next as the phone shows it, over the full player, with a list's shuffle and repeat
    /// at its foot.
    struct UpNextSheet: View {
        let playback: PlaybackQueue
        let onClose: @MainActor () -> Void

        var body: some View {
            NavigationStack {
                UpNext(playback: playback)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            SheetCloseButton(action: onClose)
                        }
                    }
                    .upNextShuffleAndRepeat(playback)
            }
            .partHeightSheet()
        }
    }

    extension View {
        /// A list's shuffle and repeat at the foot of Up Next, wherever it shows.
        func upNextShuffleAndRepeat(_ playback: PlaybackQueue) -> some View {
            modifier(UpNextShuffleAndRepeat(playback: playback))
        }
    }

    private struct UpNextShuffleAndRepeat: ViewModifier {
        let playback: PlaybackQueue

        @Environment(\.spacing) private var spacing

        func body(content: Content) -> some View {
            content.safeAreaBar(edge: .bottom) {
                if PlayerBar.offersShuffleAndRepeat(playback) {
                    HStack {
                        ShuffleToggle(playback: playback)
                        Spacer(minLength: 0)
                        RepeatToggle(playback: playback)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, spacing.stackGap)
                }
            }
        }
    }
#endif
