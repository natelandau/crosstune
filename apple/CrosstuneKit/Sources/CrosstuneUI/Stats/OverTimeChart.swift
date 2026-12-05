import Accessibility
import Charts
import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// The bar a tap or the pointer leaves selected in Over time.
enum OverTimeSelection {
    /// With a pointer the selection follows it, and leaving the chart clears it. With touch a tap
    /// selects a bar, a tap on the selected bar clears it, and the lift that ends a tap, `picked`
    /// nil, keeps it.
    static func next(current: String?, picked: String?, followsPointer: Bool) -> String? {
        if followsPointer { return picked }
        guard let picked else { return current }
        return picked == current ? nil : picked
    }
}

/// One bar of Over time and the same month of the year before, when the period compares with one.
struct OverTimePoint: Identifiable {
    /// `YYYY-MM` for a month, `YYYY` for a year.
    let label: String
    let value: Int
    let previousLabel: String?
    let previous: Int?

    var id: String { label }

    /// The points of `measure` over the period. A month before tracking started counts as 0.
    static func points(_ stats: PeriodStats, measure: StatsMeasure) -> [OverTimePoint] {
        stats.series.enumerated().map { index, point in
            let before = stats.previousSeries.indices.contains(index) ? stats.previousSeries[index] : nil
            return OverTimePoint(
                label: point.label, value: measure.value(point.values) ?? 0, previousLabel: before?.label,
                previous: before.flatMap { measure.value($0.values) })
        }
    }

    /// The mean of the points' values, 0 with none.
    static func average(_ points: [OverTimePoint]) -> Double {
        points.isEmpty ? 0 : Double(points.reduce(0) { $0 + $1.value }) / Double(points.count)
    }
}

/// One chart of the chosen measure across the period: a bar per month (or per year in a long All
/// time), the year before as gray bars behind, and a dashed line at the average. Selecting a bar
/// puts its value in the headline.
struct OverTimeChart: View {
    let model: StatsModel
    let overview: StatsOverview
    let today: String
    let stats: PeriodStats

    @State private var selected: String?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.spacing) private var spacing
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 160

    private var measure: StatsMeasure { model.measure }
    private var color: Color { Palette.stats(measure.color, scheme: scheme) }
    private var points: [OverTimePoint] { OverTimePoint.points(stats, measure: measure) }
    private var selectedPoint: OverTimePoint? { selected.flatMap { label in points.first { $0.label == label } } }

    var body: some View {
        StatsCard(
            StatsCopy.monthsHeader, systemImage: "chart.bar.fill", color: measure.color, headline: headline, line: line
        ) {
            chips
        } content: {
            VStack(alignment: .leading, spacing: spacing(8)) {
                chart
                legend
            }
        }
        .onChange(of: stats.period) { selected = nil }
        .onChange(of: measure) { selected = nil }
    }

    private var headline: Text {
        let value: String =
            if let selectedPoint {
                StatsCopy.measureValue(measure, selectedPoint.value)
            } else {
                measure.value(stats.totals).map { StatsCopy.measureValue(measure, $0) } ?? StatsCopy.notRecordedValue
            }
        return Text(value).foregroundStyle(color).monospacedDigit()
    }

    private var line: String {
        guard let point = selectedPoint else {
            let scope = StatsCopy.periodScope(stats.period, today: today, firstMonth: overview.firstMonth)
            return StatsCopy.measureUnitLine(measure, measure.value(stats.totals) ?? 0, scope: scope)
        }
        let scope = StatsCopy.seriesScope(point.label)
        guard let previous = point.previous, let previousLabel = point.previousLabel else {
            return StatsCopy.measureUnitLine(measure, point.value, scope: scope)
        }
        return StatsCopy.selectedBarLine(
            measure, point.value, scope: scope, previous: previous, previousScope: StatsCopy.seriesScope(previousLabel))
    }

    /// One chip per measure the page offers. The chosen chip takes a light tint of its measure's
    /// color and a ring in the full color, with its label in the normal text color.
    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: spacing(8)) {
                ForEach(model.measures, id: \.self) { option in
                    let isChosen = option == measure
                    let tone = Palette.stats(option.color, scheme: scheme)
                    Chip(
                        .choice(isChosen: isChosen),
                        color: isChosen ? StatsStyle.chosenChip(tone) : nil,
                        labelColor: isChosen ? Palette.textPrimary : nil,
                        ring: isChosen ? tone : nil
                    ) {
                        model.select(measure: option)
                    } label: {
                        Text(StatsCopy.measureLabel(option))
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollIndicators(.hidden)
    }

    private var chart: some View {
        let points = points
        let average = OverTimePoint.average(points)
        let highest = points.flatMap { [$0.value, $0.previous ?? 0] }.max() ?? 0
        return Chart {
            ForEach(points) { point in
                if let previous = point.previous {
                    BarMark(
                        x: .value(StatsCopy.monthsHeader, point.label), yStart: .value(measureName, 0),
                        yEnd: .value(measureName, previous), width: .ratio(0.8)
                    )
                    .foregroundStyle(Palette.textTertiary)
                    .cornerRadius(2)
                    .accessibilityHidden(true)
                }
                BarMark(
                    x: .value(StatsCopy.monthsHeader, point.label), yStart: .value(measureName, 0),
                    yEnd: .value(measureName, point.value), width: .ratio(0.5)
                )
                .foregroundStyle(
                    selected == nil || selected == point.label ? color : StatsStyle.unselectedBar(color)
                )
                .cornerRadius(2)
                .accessibilityLabel(StatsCopy.seriesName(point.label))
                .accessibilityValue(StatsCopy.measureValue(measure, point.value))
            }
            if !points.isEmpty {
                RuleMark(y: .value(measureName, average))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .top, alignment: .leading, spacing: 2) {
                        Text(StatsCopy.averageLine(measure, average))
                            .font(.platform(.caption))
                            .foregroundStyle(.textSecondary)
                    }
                    .accessibilityLabel(StatsCopy.averageLine(measure, average))
            }
        }
        .chartYScale(domain: 0...max(Double(highest), average, 1))
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: Self.axisLabels(points.map(\.label))) { value in
                AxisValueLabel {
                    if let label = value.as(String.self) {
                        Text(StatsCopy.seriesAxisLabel(label))
                    }
                }
            }
        }
        .chartXSelection(
            value: Binding(
                get: { selected },
                set: { picked in
                    selected = OverTimeSelection.next(
                        current: selected, picked: picked, followsPointer: PageStyle.chartSelectionFollowsPointer)
                })
        )
        .modifier(TapSelectsBar())
        .accessibilityChartDescriptor(OverTimeAudioGraph(measure: measure, points: points))
        .frame(height: chartHeight)
        .phoneAnimation(value: measure)
    }

    private var measureName: String { StatsCopy.measureLabel(measure) }

    /// The two years the bars compare, only when the period holds the year before's bars.
    @ViewBuilder private var legend: some View {
        if case .year(let year) = stats.period, points.contains(where: { $0.previous != nil }) {
            HStack(spacing: spacing(16)) {
                legendItem(String(year), color: color)
                legendItem(String(year - 1), color: Palette.textTertiary)
            }
            .font(.platform(.footnote))
            .foregroundStyle(.textSecondary)
            .accessibilityHidden(true)
        }
    }

    private func legendItem(_ name: String, color: Color) -> some View {
        HStack(spacing: spacing(6)) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(name).monospacedDigit()
        }
    }

    /// The bars that carry an axis label: every one up to 12, else an even spread of about 12, so
    /// a long All time's labels never crowd each other.
    static func axisLabels(_ labels: [String]) -> [String] {
        let step = max(1, (labels.count + 11) / 12)
        return labels.enumerated().filter { $0.offset.isMultiple(of: step) }.map(\.element)
    }
}

/// On touch, a tap selects the bar under it, so a drag across the chart still scrolls the page. A
/// pointer keeps the chart's own hover selection.
private struct TapSelectsBar: ViewModifier {
    func body(content: Content) -> some View {
        if PageStyle.chartSelectionFollowsPointer {
            content
        } else {
            content.chartGesture { proxy in
                SpatialTapGesture().onEnded { tap in
                    proxy.selectXValue(at: tap.location.x)
                }
            }
        }
    }
}

/// Over time as an audio graph, so VoiceOver can play the bars as tones.
private struct OverTimeAudioGraph: AXChartDescriptorRepresentable {
    let measure: StatsMeasure
    let points: [OverTimePoint]

    func makeChartDescriptor() -> AXChartDescriptor {
        let name = StatsCopy.measureLabel(measure)
        let measure = measure
        let highest = Double(points.map(\.value).max() ?? 0)
        let xAxis = AXCategoricalDataAxisDescriptor(
            title: StatsCopy.monthsHeader, categoryOrder: points.map { StatsCopy.seriesName($0.label) })
        let yAxis = AXNumericDataAxisDescriptor(
            title: name, range: 0...max(highest, 1), gridlinePositions: []
        ) { value in
            StatsCopy.measureValue(measure, Int(value))
        }
        let series = AXDataSeriesDescriptor(
            name: name, isContinuous: false,
            dataPoints: points.map { AXDataPoint(x: StatsCopy.seriesName($0.label), y: Double($0.value)) })
        return AXChartDescriptor(
            title: StatsCopy.monthsHeader, summary: nil, xAxis: xAxis, yAxis: yAxis, additionalAxes: [],
            series: [series])
    }
}
