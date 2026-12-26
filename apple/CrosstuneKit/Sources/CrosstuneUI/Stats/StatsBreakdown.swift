import CrosstuneCommands
import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// Which of a breakdown's rows show: the top few, then every one once opened.
enum StatsBreakdown {
    /// How many rows show before Show all.
    static let visibleCount = 6

    /// The rows that show, and whether the card has more than `limit` rows, so it carries the
    /// Show all and Show less button.
    static func visible<Row>(_ rows: [Row], expanded: Bool, limit: Int = visibleCount) -> (
        shown: [Row], expands: Bool
    ) {
        let expands = rows.count > limit
        return (expanded || !expands ? rows : Array(rows.prefix(limit)), expands)
    }
}

/// The Keys breakdown as ranked rows: a row per key, and a row per key and mode.
enum KeyRanking {
    struct Row: Hashable {
        let key: String
        /// Nil for the key's own row.
        let mode: String?
        let count: Int

        /// `D` for a key's own row, `D major` or `A dorian` for a key and mode.
        var name: String { mode.map { "\(key) \($0)" } ?? key }
    }

    /// The Keys rows, most tunes first. A key's own row counts every tune in the key, so it matches
    /// the catalog its key filter shows; a mode row counts that key's tunes with the mode, which
    /// also count in the key's row. Mode `other` says nothing about a tune, so it has no row.
    /// Ties keep the key order, a key's own row before its modes.
    static func rows(_ keyRows: [Stats.KeyRow]) -> [Row] {
        let rows = keyRows.flatMap { keyRow in
            [Row(key: keyRow.key, mode: nil, count: keyRow.count)]
                + keyRow.modes.filter { $0.value != "other" }.map {
                    Row(key: keyRow.key, mode: $0.value, count: $0.count)
                }
        }
        return rows.enumerated()
            .sorted { a, b in
                a.element.count != b.element.count ? a.element.count > b.element.count : a.offset < b.offset
            }
            .map(\.element)
    }
}

/// One row of a breakdown card, as it shows and what it opens.
struct BreakdownRow: Identifiable {
    /// Unique within the breakdown.
    let id: String
    /// The value as the row names it: `Irish`, `D`, `A dorian`.
    let name: String
    let count: Int
    /// The key a Keys row draws as its chip and bar color; nil for any other breakdown.
    let key: KeyModeText?
    /// The catalog filters the row opens with, or nil for a row that only reads.
    let filters: [CatalogFacet: String]?

    /// The Keys rows, each opening the catalog at its key, or its key and mode.
    static func keys(_ keyRows: [Stats.KeyRow]) -> [BreakdownRow] {
        KeyRanking.rows(keyRows).map { row in
            BreakdownRow(
                id: "\(row.key)\u{0}\(row.mode ?? "")", name: row.name, count: row.count,
                key: KeyModeText(key: row.key, mode: row.mode),
                filters: row.mode.map { StatsLink.keyMode(key: row.key, mode: $0) } ?? StatsLink.key(row.key))
        }
    }

    /// The rows of one attribute's breakdown, each opening the catalog at its value where the
    /// stats page lets it.
    static func values(_ values: [Stats.Value], facet: CatalogFacet) -> [BreakdownRow] {
        values.map { value in
            BreakdownRow(
                id: value.value, name: value.value, count: value.count, key: nil,
                filters: StatsLink.value(value.value, facet: facet))
        }
    }
}

/// One breakdown as a card of ranked rows, describing today's catalog in every period. Past six
/// rows the rest wait behind Show all, which expands the card in place and becomes Show less.
struct BreakdownCard: View {
    let title: String
    let systemImage: String
    /// The finding over the rows, such as `Mostly D`; nil for a card that states none.
    let headline: String?
    let rows: [BreakdownRow]
    @Binding var expanded: Bool
    /// Nil where values only read, as in the Mac Settings window.
    let open: CatalogTapThrough?

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let parts = StatsBreakdown.visible(rows, expanded: expanded)
        let top = rows.first?.count ?? 0
        StatsCard(
            title, systemImage: systemImage, color: nil, headline: headline.map { Text($0) }, line: StatsCopy.today
        ) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(parts.shown) { row in
                        rowView(row, top: top)
                    }
                }
                .statsDrawsInWhenShown()
                if parts.expands {
                    Button(expanded ? StatsCopy.showLess : StatsCopy.showAll) {
                        expanded.toggle()
                    }
                    .buttonStyle(.text)
                    .frame(minHeight: PageStyle.minTarget)
                }
            }
        }
    }

    @ViewBuilder private func rowView(_ row: BreakdownRow, top: Int) -> some View {
        let ranked = RankedRow(
            row.name, value: groupedThousands(row.count), amount: row.count, top: top, barColor: barColor(row),
            label: StatsCopy.valueLabel(row.name, row.count)
        ) {
            if let key = row.key {
                KeyPill(key.key, suffix: key.suffix, size: .compact)
            }
        }
        if let open, let filters = row.filters {
            Button {
                open(filters)
            } label: {
                ranked
            }
            .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.pressedOpacity))
        } else {
            ranked
        }
    }

    /// A key's bar in its key's color, or secondary text for a value that is not a key.
    private func barColor(_ row: BreakdownRow) -> Color {
        row.key.flatMap { KeyColor.pillColors(key: $0.key, scheme: scheme, chosen: true)?.background.color }
            ?? Palette.textSecondary
    }
}
