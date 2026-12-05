import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// One tile per measure the page offers, in one row where the column has room for it and two
/// across where it does not. Tapping a tile shows its measure in Over time.
struct StatTiles: View {
    let model: StatsModel
    let overview: StatsOverview
    let today: String
    let stats: PeriodStats

    @Environment(\.spacing) private var spacing
    @ScaledMetric(relativeTo: .body) private var tileMinWidth: CGFloat = 150

    var body: some View {
        let measures = model.measures
        ViewThatFits(in: .horizontal) {
            // Each tile fills its row's height, so tiles with and without a note stay level.
            HStack(alignment: .top, spacing: spacing(12)) {
                ForEach(measures, id: \.self) { measure in
                    tile(measure).frame(minWidth: tileMinWidth)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Grid(horizontalSpacing: spacing(12), verticalSpacing: spacing(12)) {
                ForEach(Array(stride(from: 0, to: measures.count, by: 2)), id: \.self) { start in
                    GridRow(alignment: .top) {
                        ForEach(measures[start..<min(start + 2, measures.count)], id: \.self) { measure in
                            tile(measure)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .statsDrawsInWhenShown()
    }

    private func tile(_ measure: StatsMeasure) -> some View {
        StatTile(
            measure: measure,
            total: measure.value(stats.totals),
            series: stats.series.map { Double(measure.value($0.values) ?? 0) },
            note: Self.note(measure, stats: stats, overview: overview, today: today),
            isSelected: model.measure == measure
        ) {
            model.select(measure: measure)
        }
    }

    /// The line under a tile's sparkline: its change from the year before, "First year", the
    /// header's Since date in All time, or why time playing has no value. Nil for time playing
    /// with no events at all, which shows 0 with no note.
    static func note(_ measure: StatsMeasure, stats: PeriodStats, overview: StatsOverview, today: String) -> String? {
        if measure == .timePlaying && overview.trackingStart == nil { return nil }
        switch stats.period {
        case .allTime:
            return StatsCopy.periodHeaderLabel(.allTime, today: today, firstMonth: overview.firstMonth)
        case .year(let year):
            guard let value = measure.value(stats.totals) else {
                return overview.trackingStart.map(StatsCopy.notRecordedBefore)
            }
            guard let previous = stats.previous.flatMap({ measure.value($0) }) else { return StatsCopy.firstYear }
            return StatsCopy.changeLine(measure, value: value, previous: previous, previousYear: year - 1)
        }
    }
}

/// One measure's tile: its icon and name, the period's value in the measure's color, a sparkline
/// of the period, and the change from the year before. The selected tile carries a ring.
private struct StatTile: View {
    let measure: StatsMeasure
    /// The period's value, or nil for time playing before tracking began.
    let total: Int?
    let series: [Double]
    let note: String?
    let isSelected: Bool
    let select: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.spacing) private var spacing
    @Environment(\.statsDrawn) private var drawn
    @ScaledMetric(relativeTo: .body) private var sparklineHeight: CGFloat = 32

    var body: some View {
        let value = StatsCopy.totalValue(measure, total)
        // Counts up from 0 as the tile draws in.
        let shown = total.map { drawn ? $0 : 0 }
        let color = Palette.stats(measure.color, scheme: scheme)
        let shape = RoundedRectangle(cornerRadius: PageStyle.surfaceRadius)
        Button(action: select) {
            VStack(alignment: .leading, spacing: spacing(8)) {
                HStack(spacing: spacing(6)) {
                    StatsIconSquare(systemImage: measure.systemImage, color: measure.color)
                    Text(StatsCopy.measureLabel(measure))
                        .font(PageStyle.secondary)
                        .foregroundStyle(.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(StatsCopy.totalValue(measure, shown))
                    .font(.platform(.title, mac: .readout).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .statsCount(Double(shown ?? 0))
                Sparkline(values: series, color: color)
                    .frame(height: sparklineHeight)
                    .statsChangeFade(series)
                if let note {
                    Text(note)
                        .font(.platform(.footnote))
                        .monospacedDigit()
                        .foregroundStyle(.textSecondary)
                }
            }
            .padding(PageStyle.startCardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.surface, in: shape)
            .overlay {
                if isSelected {
                    shape.strokeBorder(color, lineWidth: 2)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.pressedOpacity))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(StatsCopy.measureLabel(measure))
        .accessibilityValue([value, note].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension StatsMeasure {
    /// The data color the measure draws in, from its tile to its Over time bars.
    var color: Palette.StatsColor {
        switch self {
        case .tunesAdded: .tunesAdded
        case .tunesLearned: .tunesLearned
        case .recordings: .recordings
        case .timePlaying: .timePlaying
        }
    }

    /// The measure's icon, the same in its tile, its chip, and its section.
    var systemImage: String {
        switch self {
        case .tunesAdded: "plus"
        case .tunesLearned: "checkmark"
        case .recordings: "waveform"
        case .timePlaying: "play.fill"
        }
    }
}
