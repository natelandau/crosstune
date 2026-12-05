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
        let keys = keyTexts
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
                            if let key = keys[tune.tuneID] {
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

    /// Each listed tune's key, read in one pass over the catalog.
    private var keyTexts: [String: KeyModeText] {
        let listed = Set(tunes.map(\.tuneID))
        var keys: [String: KeyModeText] = [:]
        for tune in view.input.tunes where listed.contains(tune.id) {
            keys[tune.id] = KeyModeText(key: tune.key, modes: tune.modes)
        }
        return keys
    }
}
