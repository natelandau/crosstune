import CrosstuneCommands
import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// The tools How you play has a tile for, in the order the tiles show.
enum PlayTileKind: Hashable, CaseIterable, Sendable {
    case speed, loops, keys, isolate, links, skipped

    var label: String {
        switch self {
        case .speed: PlayerToolText.speed
        case .loops: PlayerToolText.loops
        case .keys: "Keys you played in"
        case .isolate: PlayerToolText.isolate
        case .links: StatsCopy.linksLabel
        case .skipped: "Skipped"
        }
    }
}

/// One row of a How you play tile's list.
struct PlayListRow: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let value: String
    /// Where the row's bar starts and ends on its track, each from 0 to 1.
    let bar: ClosedRange<Double>
    /// Whether the bar marks a range on a fixed track rather than a share of the top row.
    let isRange: Bool
    /// The key chip before the name, or nil for none.
    let key: KeyModeText?
    /// The tune the row opens, or nil for a row that only reads.
    let tuneID: String?
    /// What VoiceOver reads for the row.
    let label: String

    /// A row VoiceOver reads as `name, value` unless `label` is given.
    init(
        id: String, name: String, value: String, bar: ClosedRange<Double>, isRange: Bool = false,
        key: KeyModeText? = nil, tuneID: String? = nil, label: String? = nil
    ) {
        self.id = id
        self.name = name
        self.value = value
        self.bar = bar
        self.isRange = isRange
        self.key = key
        self.tuneID = tuneID
        self.label = label ?? "\(name), \(value)"
    }
}

/// One How you play tile: the tool's label, its value and detail, and the ranked list it opens.
struct PlayTile: Identifiable, Equatable, Sendable {
    let kind: PlayTileKind
    let value: String
    let detail: String?
    let rows: [PlayListRow]
    /// The line under the list, or nil for none.
    var note: String?

    var id: PlayTileKind { kind }
    var label: String { kind.label }

    /// Whether tapping the tile opens a list. A tile with no rows only reads.
    var opens: Bool { !rows.isEmpty }

    /// The Speed list's track runs from half speed to full speed.
    private static let speedTrack = 50.0...100.0

    /// The tiles of the tools the musician used in the period, in their fixed order. Build them
    /// for the How you play card, which shows only when this holds a tile.
    nonisolated static func tiles(_ play: PlayStats, view: StatsView) -> [PlayTile] {
        let lists = PlayListBuilder(play, view: view)
        return [
            play.speed.map { speed($0, lists) },
            play.loops.map { loops($0, lists) },
            play.keys.map { keys($0, lists) },
            play.isolate.map { isolate($0, lists) },
            play.links.map { links($0, lists) },
            play.skipped.map { skipped($0, lists, view: view) },
        ].compactMap { $0 }
    }

    private nonisolated static func speed(_ speed: PlayStats.Speed, _ lists: PlayListBuilder) -> PlayTile {
        PlayTile(
            kind: .speed, value: StatsCopy.speedTileValue(speed), detail: StatsCopy.speedTileDetail(speed),
            rows: speed.rows.map(lists.speedRow))
    }

    private nonisolated static func loops(_ loops: PlayStats.Loops, _ lists: PlayListBuilder) -> PlayTile {
        let top = loops.rows.first?.ms ?? 0
        return PlayTile(
            kind: .loops, value: StatsCopy.formatTimePlaying(loops.totalMs),
            detail: "on \(StatsCopy.count(loops.loopCount, "loop", "loops"))",
            rows: loops.rows.map { lists.loopRow($0, top: top) })
    }

    private nonisolated static func keys(_ keys: PlayStats.Keys, _ lists: PlayListBuilder) -> PlayTile {
        let top = keys.rows.first?.ms ?? 0
        return PlayTile(
            kind: .keys, value: StatsCopy.keysTileValue(keys), detail: StatsCopy.keysTileDetail(keys),
            rows: keys.rows.map { lists.keyRow($0, top: top) })
    }

    private nonisolated static func isolate(_ isolate: PlayStats.Isolate, _ lists: PlayListBuilder) -> PlayTile {
        let top = isolate.rows.first?.sessions ?? 0
        let solo = "\(PlayerToolText.solo) \(groupedThousands(isolate.solo))"
        let mute = "\(PlayerToolText.mute) \(groupedThousands(isolate.mute))"
        return PlayTile(
            kind: .isolate, value: StatsCopy.countTimes(isolate.sessions),
            detail: solo + TuneDetailText.separator + mute,
            rows: isolate.rows.map {
                lists.tuneRow($0.tuneID, value: StatsCopy.countTimes($0.sessions), amount: $0.sessions, top: top)
            })
    }

    private nonisolated static func links(_ links: PlayStats.Links, _ lists: PlayListBuilder) -> PlayTile {
        let top = links.rows.first?.plays ?? 0
        return PlayTile(
            kind: .links, value: StatsCopy.countPlays(links.plays),
            detail: links.rows.first.map { StatsCopy.linksTileDetail(service: $0.service) },
            rows: links.rows.map { lists.serviceRow($0, top: top) },
            note: links.openedExternally > 0
                ? "\(groupedThousands(links.openedExternally)) opened in their own app or site" : nil)
    }

    private nonisolated static func skipped(
        _ skipped: PlayStats.Skipped, _ lists: PlayListBuilder, view: StatsView
    ) -> PlayTile {
        let top = skipped.rows.first?.skipped ?? 0
        return PlayTile(
            kind: .skipped, value: StatsCopy.countTimes(skipped.skipped),
            detail: skipped.rows.first.flatMap { view.tuneTitles[$0.tuneID] }.map { "Most often \($0)" },
            rows: skipped.rows.map {
                // Skips of every play of the tune in lists: `9 of 14`.
                let value = "\(groupedThousands($0.skipped)) of \(groupedThousands($0.plays))"
                return lists.tuneRow($0.tuneID, value: value, amount: $0.skipped, top: top)
            })
    }

    /// Where a speed sits on the Speed list's track, from 0 at half speed to 1 at full speed.
    fileprivate static func speedShare(_ percent: Int) -> Double {
        ((Double(percent) - speedTrack.lowerBound) / (speedTrack.upperBound - speedTrack.lowerBound))
            .clamped(min: 0, max: 1)
    }
}

/// Builds the rows of the tiles' lists with the titles and keys of the period's tunes.
private struct PlayListBuilder {
    let view: StatsView
    /// The key of each tune a list row with a key chip names.
    let keys: [String: KeyModeText]

    init(_ play: PlayStats, view: StatsView) {
        self.view = view
        keys = view.keyTexts(
            of: (play.speed?.rows.map(\.tuneID) ?? []) + (play.isolate?.rows.map(\.tuneID) ?? [])
                + (play.skipped?.rows.map(\.tuneID) ?? []))
    }

    private func title(_ tuneID: String) -> String { view.tuneTitles[tuneID] ?? "" }

    /// A bar from the track's start that measures `amount` against the top row's `top`.
    private func shareBar(_ amount: Int, top: Int) -> ClosedRange<Double> {
        0...RankedRow<EmptyView>.share(count: amount, max: top)
    }

    /// A row that names a tune, shows its key chip, and opens it.
    func tuneRow(_ tuneID: String, value: String, amount: Int, top: Int) -> PlayListRow {
        PlayListRow(
            id: tuneID, name: title(tuneID), value: value, bar: shareBar(amount, top: top), key: keys[tuneID],
            tuneID: tuneID)
    }

    func speedRow(_ row: PlayStats.SpeedRow) -> PlayListRow {
        let name = title(row.tuneID)
        let first = PlayTile.speedShare(row.firstPercent)
        let latest = PlayTile.speedShare(row.latestPercent)
        return PlayListRow(
            id: row.tuneID, name: name, value: StatsCopy.speedRange(from: row.firstPercent, to: row.latestPercent),
            bar: min(first, latest)...max(first, latest), isRange: true, key: keys[row.tuneID], tuneID: row.tuneID,
            // The arrow in the value reads poorly aloud, so VoiceOver hears "60% to 100%".
            label: "\(name), \(StatsCopy.speedChange(from: row.firstPercent, to: row.latestPercent))")
    }

    func loopRow(_ row: PlayStats.LoopRow, top: Int) -> PlayListRow {
        let loop = StatsCopy.loopName(label: row.label, startMs: row.startMs, endMs: row.endMs)
        return PlayListRow(
            id: row.loopID, name: row.tuneID.map { loop + TuneDetailText.separator + title($0) } ?? loop,
            value: StatsCopy.formatTimePlaying(row.ms), bar: shareBar(row.ms, top: top), tuneID: row.tuneID)
    }

    func keyRow(_ row: PlayStats.KeyRow, top: Int) -> PlayListRow {
        PlayListRow(
            id: row.key,
            name: row.shiftedMs > 0
                ? row.key + TuneDetailText.separator + StatsCopy.byPitchShift(row.shiftedMs) : row.key,
            value: StatsCopy.formatTimePlaying(row.ms), bar: shareBar(row.ms, top: top),
            key: KeyModeText(key: row.key, modes: []))
    }

    func serviceRow(_ row: PlayStats.ServicePlays, top: Int) -> PlayListRow {
        PlayListRow(
            id: row.service, name: LinkText.providerLabel(row.service), value: StatsCopy.countPlays(row.plays),
            bar: shareBar(row.plays, top: top))
    }
}

/// How the musician used the player in the period: a tile for each tool they used, each with a
/// label, a value, and a line of detail. Tapping a tile opens its ranked list under the tiles, and
/// tapping it again or another tile closes it. Show it only when `tiles` holds a tile.
struct HowYouPlayCard: View {
    let play: PlayStats
    let tiles: [PlayTile]
    /// Two tiles across rather than three.
    let compact: Bool

    /// The tile whose list shows while that tile shows and has rows. Nothing is open at first.
    @State private var openKind: PlayTileKind?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.spacing) private var spacing

    var body: some View {
        let open = tiles.first { $0.kind == openKind && $0.opens }
        let color = Palette.stats(.timePlaying, scheme: scheme)
        StatsCard(
            StatsCopy.howYouPlayHeader, systemImage: "slider.horizontal.3", color: .timePlaying,
            headline: StatsCopy.howYouPlayHeadline(play).map { Text($0) }, line: StatsCopy.howYouPlayLine
        ) {
            VStack(alignment: .leading, spacing: spacing(12)) {
                CardRowsLayout(
                    horizontalSpacing: spacing(8), verticalSpacing: spacing(8), columns: compact ? 2 : 3
                ) {
                    ForEach(tiles) { tile in
                        // Opening one tile closes any other; a tile with no rows is not a button.
                        PlayTileButton(tile: tile, isSelected: tile.kind == open?.kind, color: color) {
                            openKind = open?.kind == tile.kind ? nil : tile.kind
                        }
                    }
                }
                if let open {
                    PlayTileList(tile: open, color: color)
                        // Each list opens fresh and draws its bars in.
                        .id(open.kind)
                        .transition(.opacity)
                }
            }
            .statsAnimation(value: open?.kind)
        }
    }
}

/// A tile's label, value, and detail on its tint. A tile that opens a list is a button with a
/// ring while its list shows; one that opens nothing only reads.
private struct PlayTileButton: View {
    let tile: PlayTile
    let isSelected: Bool
    let color: Color
    let toggle: () -> Void

    @Environment(\.spacing) private var spacing

    var body: some View {
        if tile.opens {
            Button(action: toggle) { face }
                .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.pressedOpacity))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tile.label)
                .accessibilityValue([tile.value, tile.detail].compactMap { $0 }.joined(separator: ", "))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            face.accessibilityElement(children: .combine)
        }
    }

    private var face: some View {
        let shape = RoundedRectangle(cornerRadius: PageStyle.surfaceRadius)
        return VStack(alignment: .leading, spacing: spacing(4)) {
            Text(tile.label)
                .font(.platform(.footnote))
            Text(tile.value)
                .font(.platform(.title3, mac: .readout).weight(.semibold))
                .monospacedDigit()
                .contentMask()
            if let detail = tile.detail {
                Text(detail)
                    .font(.platform(.footnote))
                    // The Skipped detail names a tune.
                    .contentMask()
            }
        }
        // Secondary text falls under 4.5:1 on the tint over the card's surface in light mode, so
        // every line is primary.
        .foregroundStyle(.textPrimary)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(spacing(12))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(StatsStyle.highlightCard(color), in: shape)
        .overlay {
            if isSelected {
                shape.strokeBorder(color, lineWidth: 2)
            }
        }
        .contentShape(shape)
    }
}

/// An open tile's ranked list, whose bars draw in as it opens, and the line under it.
private struct PlayTileList: View {
    let tile: PlayTile
    let color: Color

    @State private var drawn = false
    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(alignment: .leading, spacing: spacing(8)) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(tile.rows) { row in
                    if let tuneID = row.tuneID {
                        StatsOpenLink(target: .tune(tuneID)) { rankedRow(row) }
                    } else {
                        rankedRow(row)
                    }
                }
            }
            if let note = tile.note {
                Text(note)
                    .font(PageStyle.secondary)
                    .monospacedDigit()
                    .foregroundStyle(.textSecondary)
            }
        }
        .environment(\.statsDrawn, drawn)
        .onAppear { drawn = true }
        // Rows name tunes and loops.
        .contentMask()
    }

    private func rankedRow(_ row: PlayListRow) -> some View {
        RankedRow(
            row.name, value: row.value, bar: row.bar, isRange: row.isRange, barColor: color, label: row.label
        ) {
            if let key = row.key {
                KeyPill(key.key, suffix: key.suffix, size: .compact)
            }
        }
    }
}
