import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// What Most played ranks the period's tunes by.
enum MostPlayedMeasure: Hashable, CaseIterable, Sendable {
    case plays, time

    var label: String {
        switch self {
        case .plays: StatsCopy.mostPlayedPlaysLabel
        case .time: StatsCopy.mostPlayedTimeLabel
        }
    }

    /// The card's secondary line while this ranking shows.
    var line: String {
        switch self {
        case .plays: StatsCopy.mostPlayedPlaysLine
        case .time: StatsCopy.mostPlayedLine
        }
    }
}

/// One row of a Most played ranking: the tune, the number its bar measures, and the value text.
struct MostPlayedRow: Equatable {
    let tuneID: String
    let amount: Int
    let value: String
}

/// Most played's two rankings of one period. Decides which ranking the card shows and whether it
/// offers the switch, so a period with only one ranking never shows an empty list.
struct MostPlayedRankings: Equatable {
    let byPlays: [PlayStats.TunePlays]
    let byTime: [PeriodStats.TunePlayingTime]

    /// The rankings of one period, from its stats and its play stats.
    static func of(_ stats: PeriodStats, play: PlayStats) -> MostPlayedRankings {
        MostPlayedRankings(byPlays: play.mostPlayedByPlays, byTime: stats.mostPlayed)
    }

    var isEmpty: Bool { byPlays.isEmpty && byTime.isEmpty }

    /// Whether the card shows the Plays and Time switch: only when both rankings have rows.
    var offersSwitch: Bool { !byPlays.isEmpty && !byTime.isEmpty }

    /// The ranking the card shows for the `chosen` one: it, unless it has no rows and the other has.
    func shown(_ chosen: MostPlayedMeasure) -> MostPlayedMeasure {
        offersSwitch ? chosen : (byPlays.isEmpty ? .time : .plays)
    }

    /// Build the rows the card lists for `measure`, each with the amount its bar measures and the
    /// value text, so the card draws either ranking the same way.
    func rows(_ measure: MostPlayedMeasure) -> [MostPlayedRow] {
        switch measure {
        case .plays:
            byPlays.map { MostPlayedRow(tuneID: $0.tuneID, amount: $0.plays, value: StatsCopy.countPlays($0.plays)) }
        case .time:
            byTime.map { MostPlayedRow(tuneID: $0.tuneID, amount: $0.ms, value: StatsCopy.formatTimePlaying($0.ms)) }
        }
    }
}

/// The tunes played most in the period, by plays or by time playing recordings, each with its key
/// chip, a bar in the time-playing color, and the value. A switch picks the ranking when both have
/// rows. A row opens the tune. Shown only when either ranking has a row.
struct MostPlayedCard: View {
    let model: StatsModel
    let rankings: MostPlayedRankings
    let view: StatsView

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let measure = rankings.shown(model.mostPlayedMeasure)
        let rows = rankings.rows(measure)
        let top = rows.first?.amount ?? 0
        let color = Palette.stats(.timePlaying, scheme: scheme)
        let keys = view.keyTexts(of: rankings.byPlays.map(\.tuneID) + rankings.byTime.map(\.tuneID))
        StatsCard(
            StatsCopy.mostPlayedHeader, systemImage: "play.fill", color: .timePlaying,
            headline: rows.first.flatMap { view.tuneTitles[$0.tuneID] }.map { Text($0) },
            line: measure.line
        ) {
            if rankings.offersSwitch {
                SegmentedControl(
                    StatsCopy.mostPlayedRankingLabel,
                    selection: Binding(get: { measure }, set: { model.select(mostPlayed: $0) }),
                    options: MostPlayedMeasure.allCases, label: \.label
                )
                .fixedSize()
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows, id: \.tuneID) { row in
                    StatsOpenLink(target: .tune(row.tuneID)) {
                        RankedRow(
                            view.tuneTitles[row.tuneID] ?? "", value: row.value, amount: row.amount, top: top,
                            barColor: color
                        ) {
                            if let key = keys[row.tuneID] {
                                KeyPill(key.key, suffix: key.suffix, size: .compact)
                            }
                        }
                    }
                }
            }
            .statsDrawsInWhenShown()
        }
        // The headline and every row name a tune.
        .contentMask()
    }
}
