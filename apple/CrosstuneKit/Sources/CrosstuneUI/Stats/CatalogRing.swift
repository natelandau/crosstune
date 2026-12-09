import CrosstuneCommands
import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// Today's catalog in every period: a ring of the three statuses with the total in its center, a
/// legend row per status that opens the Catalog filtered to it, and one line of the other counts.
/// Always shown, at zero too.
struct CatalogCard: View {
    let counts: Stats.Counts
    /// Nil where values only read, as in the Mac Settings window.
    let open: CatalogTapThrough?

    @Environment(\.spacing) private var spacing

    var body: some View {
        let byStatus = StatusBar.byStatus(counts)
        StatsCard(StatsCopy.catalogHeader, systemImage: "books.vertical", color: .tunesLearned, line: StatsCopy.today) {
            VStack(alignment: .leading, spacing: spacing(12)) {
                // The legend sits beside the ring while its words fit on one line, else under it.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: spacing(20)) {
                        ring(byStatus)
                        legend(byStatus)
                    }
                    VStack(alignment: .leading, spacing: spacing(12)) {
                        ring(byStatus)
                        legend(byStatus)
                    }
                }
                if let line = StatsCopy.catalogCountsLine(counts) {
                    Text(line)
                        .font(PageStyle.secondary)
                        .monospacedDigit()
                        .foregroundStyle(.textSecondary)
                }
            }
        }
    }

    private func ring(_ byStatus: [String: Int]) -> some View {
        CatalogRing(byStatus: byStatus, total: counts.tunes)
            .statsDrawsInWhenShown()
    }

    private func legend(_ byStatus: [String: Int]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Vocabulary.statuses, id: \.self) { status in
                legendRow(status, count: byStatus[status] ?? 0)
            }
        }
    }

    @ViewBuilder private func legendRow(_ status: String, count: Int) -> some View {
        let row = HStack(spacing: spacing(8)) {
            // The word beside it names the status.
            StatusGlyph(status)
                .accessibilityHidden(true)
            Text(StatusStyle.label(status))
                .foregroundStyle(.textPrimary)
            Spacer(minLength: spacing(8))
            Text(groupedThousands(count))
                .monospacedDigit()
                .foregroundStyle(.textSecondary)
        }
        .font(PageStyle.body)
        .frame(minHeight: PageStyle.minTarget)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(StatsCopy.valueLabel(StatusStyle.label(status), count))
        if let open {
            Button {
                open(status: status)
            } label: {
                row
            }
            .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.pressedOpacity))
        } else {
            row
        }
    }
}

/// The ring of the three statuses, one arc per status clockwise from the top, each as long as its
/// share of the catalog, with the total in its center. The arcs sweep around from the top and the
/// total counts up as the card draws in.
private struct CatalogRing: View {
    let byStatus: [String: Int]
    let total: Int

    @Environment(\.statsDrawn) private var drawn
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 112
    @ScaledMetric(relativeTo: .body) private var stroke: CGFloat = 12

    var body: some View {
        let sweep = drawn ? 1.0 : 0
        let shownTotal = drawn ? total : 0
        ZStack {
            Circle()
                .stroke(Palette.field, lineWidth: stroke)
            ForEach(Self.arcs(byStatus), id: \.status) { arc in
                Circle()
                    .trim(from: arc.start * sweep, to: arc.end * sweep)
                    .stroke(StatusBar.color(arc.status), style: StrokeStyle(lineWidth: stroke))
                    .rotationEffect(.degrees(-90))
            }
            .statsAnimation(reduced: nil, value: sweep)
            .statsAnimation(reduced: nil, value: byStatus)
            .statsChangeFade(byStatus)
            VStack(spacing: 0) {
                Text(groupedThousands(shownTotal))
                    .font(.platform(.title2, mac: .readout).weight(.semibold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .statsCount(Double(shownTotal))
                Text(StatsCopy.tunesLabel)
                    .font(PageStyle.secondary)
                    .foregroundStyle(.textSecondary)
            }
            .padding(stroke)
        }
        .frame(width: side, height: side)
        .padding(stroke / 2)
        // The legend says each count, so the ring reads only its total.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(StatsCopy.countTunes(total))
    }

    /// Half the gap between two arcs, as a fraction of the circle.
    private static let arcGap = 0.006

    /// Each status's arc as fractions of the circle, in the vocabulary's order. A status with no
    /// tunes has no arc. With more than one arc, each is trimmed at both ends so a gap parts it from
    /// its neighbors and it reads as its own shape; a short arc gives up at most half its length.
    private static func arcs(_ byStatus: [String: Int]) -> [(status: String, start: Double, end: Double)] {
        let segments = StatusBar.segments(byStatus)
        let total = segments.reduce(0) { $0 + $1.count }
        var start = 0.0
        return segments.map { segment in
            let end = start + Double(segment.count) / Double(total)
            defer { start = end }
            let inset = segments.count > 1 ? min(arcGap, (end - start) / 4) : 0
            return (segment.status, start + inset, end - inset)
        }
    }
}
