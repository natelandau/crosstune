import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// The tunes with the most time playing recordings in the period, each with its key chip, a bar in
/// the time-playing color, and the time. A row opens the tune. Shown only when the period has a
/// most played tune.
struct MostPlayedCard: View {
    let tunes: [PeriodStats.TunePlayingTime]
    let view: StatsView

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let top = tunes.first?.ms ?? 0
        let color = Palette.stats(.timePlaying, scheme: scheme)
        StatsCard(
            StatsCopy.mostPlayedHeader, systemImage: "play.fill", color: .timePlaying,
            headline: tunes.first.flatMap { view.tuneTitles[$0.tuneID] }.map { Text($0) },
            line: StatsCopy.mostPlayedLine
        ) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(tunes, id: \.tuneID) { tune in
                    StatsOpenLink(target: .tune(tune.tuneID)) {
                        RankedRow(
                            view.tuneTitles[tune.tuneID] ?? "", value: StatsCopy.formatTimePlaying(tune.ms),
                            amount: tune.ms, top: top, barColor: color
                        ) {
                            if let key = keyText(tune.tuneID) {
                                KeyPill(key.key, suffix: key.suffix, size: .compact)
                            }
                        }
                    }
                }
            }
        }
        // The headline and every row name a tune.
        .contentMask()
    }

    private func keyText(_ tuneID: String) -> KeyModeText? {
        view.input.tunes.first { $0.id == tuneID }.flatMap { KeyModeText(key: $0.key, modes: $0.modes) }
    }
}
