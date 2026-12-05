import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// The people on the period's recordings, most recordings first, each with an initial, a bar in
/// the people color, and the count. Shown only when a recording in the period names players.
struct PlayedWithCard: View {
    let players: [PeriodStats.PlayerCount]

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let top = players.first?.count ?? 0
        let color = Palette.stats(.people, scheme: scheme)
        StatsCard(
            StatsCopy.playedWithHeader, systemImage: "person.2.fill", color: .people,
            headline: players.first.map { Text(StatsCopy.playedWithHeadline($0.name)) },
            line: StatsCopy.playedWithLine
        ) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(players, id: \.name) { player in
                    RankedRow(
                        player.name, value: StatsCopy.countRecordings(player.count), amount: player.count, top: top,
                        barColor: color
                    ) {
                        PlayerInitial(name: player.name, color: color)
                    }
                }
            }
            .statsDrawsInWhenShown()
        }
        // The headline and every row name a person.
        .contentMask()
    }
}

/// A name's first letter in a circle tinted with the people color.
private struct PlayerInitial: View {
    let name: String
    let color: Color

    @ScaledMetric(relativeTo: .footnote) private var side: CGFloat = 28

    var body: some View {
        Text(name.prefix(1).uppercased())
            .font(.platform(.footnote).weight(.semibold))
            .foregroundStyle(.textPrimary)
            .contentMask()
            .frame(width: side, height: side)
            .background(StatsStyle.iconSquare(color), in: .circle)
    }
}
