import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// The top of the stats page: what the period covers, the year between its arrows, All time, and
/// the sentence that sums the period up. Every section below follows the period chosen here.
struct PeriodHeader: View {
    let model: StatsModel
    let overview: StatsOverview
    let today: String
    let stats: PeriodStats

    @Environment(\.spacing) private var spacing

    var body: some View {
        let period = stats.period
        VStack(alignment: .leading, spacing: spacing(6)) {
            Text(StatsCopy.periodHeaderLabel(period, today: today, firstMonth: overview.firstMonth))
                .font(PageStyle.secondary)
                .foregroundStyle(.textSecondary)
            HStack(spacing: spacing(4)) {
                arrow(-1, name: StatsCopy.previousYear, systemImage: "chevron.left")
                Text(StatsCopy.periodName(period))
                    .font(.platform(.largeTitle, mac: .readout).weight(.bold))
                    .monospacedDigit()
                    .accessibilityAddTraits(.isHeader)
                arrow(1, name: StatsCopy.nextYear, systemImage: "chevron.right")
                Spacer(minLength: spacing(8))
                Chip(.choice(isChosen: period == .allTime)) {
                    model.toggleAllTime()
                } label: {
                    Text(StatsCopy.allTime)
                }
            }
            Text(summary)
                .font(PageStyle.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summary: String {
        let totals = stats.totals
        return StatsCopy.summarySentence(
            stats.period, today: today, firstMonth: overview.firstMonth, added: totals.tunesAdded,
            learned: overview.usesLearning ? totals.tunesLearned : nil, recordings: totals.recordings)
    }

    /// An arrow that steps the year. At either end, and in All time, it dims and does nothing.
    private func arrow(_ delta: Int, name: String, systemImage: String) -> some View {
        Button {
            model.stepYear(delta)
        } label: {
            Label(name, systemImage: systemImage)
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.icon)
        .disabled(!model.canStepYear(delta))
        .help(name)
    }
}
