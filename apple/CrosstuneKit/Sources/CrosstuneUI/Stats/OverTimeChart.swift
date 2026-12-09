import Accessibility
import Charts
import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// Which mark of a chart shows as selected, from the mark a tap or click chose and the mark under
/// the pointer.
struct ChartSelection<Value: Equatable> {
    /// The mark a tap, a click, or an arrow key selected.
    private(set) var tapped: Value?
    /// The mark under the pointer, on a Mac or an iPad with a pointer.
    private(set) var hovered: Value?

    init(tapped: Value? = nil, hovered: Value? = nil) {
        self.tapped = tapped
        self.hovered = hovered
    }

    /// The mark shown as selected: the one under the pointer while it hovers, else the one tapped.
    var shown: Value? { hovered ?? tapped }

    /// A tap or click on `mark`, nil off the marks, which keeps the selection. A tap on the selected
    /// mark clears it, and the hover too, since the pointer resting there would show it again; the
    /// pointer's next move brings hover back.
    mutating func tap(_ mark: Value?) {
        guard let mark else { return }
        if mark == tapped {
            tapped = nil
            hovered = nil
        } else {
            tapped = mark
        }
    }

    /// Selects `mark` from the keyboard, which takes over from the pointer.
    mutating func select(_ mark: Value) {
        tapped = mark
        hovered = nil
    }

    /// The pointer moved over `mark`, or off the marks or the chart with nil.
    mutating func hover(_ mark: Value?) { hovered = mark }

    /// Clears the tapped mark, as when the period or the measure changes.
    mutating func clear() { tapped = nil }
}

extension ChartSelection: Equatable {}

/// Which Over time bar shows as selected, by its label.
typealias OverTimeSelection = ChartSelection<String>

/// One bar of Over time and the same month of the year before, when the period compares with one.
struct OverTimePoint: Identifiable {
    /// `YYYY-MM` for a month, `YYYY` for a year.
    let label: String
    /// Nil for time playing in a point before tracking started.
    let recorded: Int?
    let previousLabel: String?
    let previous: Int?

    var id: String { label }

    /// The bar's height: 0 for a point before tracking started.
    var value: Int { recorded ?? 0 }

    /// The points of `measure` over the period.
    static func points(_ stats: PeriodStats, measure: StatsMeasure) -> [OverTimePoint] {
        stats.series.enumerated().map { index, point in
            let before = stats.previousSeries.indices.contains(index) ? stats.previousSeries[index] : nil
            return OverTimePoint(
                label: point.label, recorded: measure.value(point.values), previousLabel: before?.label,
                previous: before.flatMap { measure.value($0.values) })
        }
    }

    /// The mean of the recorded points' values, or nil with none. Points before tracking started
    /// have no value, so they stay out of the average.
    static func average(_ points: [OverTimePoint]) -> Double? {
        let recorded = points.compactMap(\.recorded)
        return recorded.isEmpty ? nil : Double(recorded.reduce(0, +)) / Double(recorded.count)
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

    @State private var selection = OverTimeSelection()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.spacing) private var spacing
    @Environment(\.statsDrawn) private var drawn
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 160
    /// The room one axis label needs, its gap included: the widest short month name at the
    /// axis's text style.
    @ScaledMetric(relativeTo: .caption2) private var axisLabelRoom: CGFloat = 30
    @State private var chartWidth: CGFloat = 0

    private var measure: StatsMeasure { model.measure }
    private var color: Color { Palette.stats(measure.color, scheme: scheme) }
    private var selected: String? { selection.shown }

    var body: some View {
        let points = OverTimePoint.points(stats, measure: measure)
        let selectedPoint = selected.flatMap { label in points.first { $0.label == label } }
        StatsCard(
            StatsCopy.monthsHeader, systemImage: "chart.bar.fill", color: measure.color,
            headline: headline(selectedPoint),
            // One number that counts to the period's total or the selected bar's value, so
            // selecting a bar updates it in place.
            headlineCount: Double(selectedPoint?.value ?? headlineValue ?? 0), line: line(selectedPoint)
        ) {
            chips
        } content: {
            VStack(alignment: .leading, spacing: spacing(8)) {
                chart(points).statsDrawsInWhenShown()
                legend(points)
            }
        }
        .onChange(of: stats.period) { selection.clear() }
        .onChange(of: measure) { selection.clear() }
    }

    /// The period's value, counting up from 0 as the card draws in. Nil for time playing before
    /// tracking began.
    private var headlineValue: Int? {
        measure.value(stats.totals).map { drawn ? $0 : 0 }
    }

    private func headline(_ selectedPoint: OverTimePoint?) -> Text {
        let value: String =
            if let selectedPoint {
                StatsCopy.totalValue(measure, selectedPoint.recorded)
            } else {
                StatsCopy.totalValue(measure, headlineValue)
            }
        return Text(value).foregroundStyle(color).monospacedDigit()
    }

    /// The line under the headline for a period or point before tracking started.
    private var notRecordedLine: String {
        overview.trackingStart.map(StatsCopy.notRecordedBefore) ?? ""
    }

    private func line(_ selectedPoint: OverTimePoint?) -> String {
        guard let point = selectedPoint else {
            guard let total = measure.value(stats.totals) else { return notRecordedLine }
            let scope = StatsCopy.periodScope(stats.period, today: today, firstMonth: overview.firstMonth)
            return StatsCopy.measureUnitLine(measure, total, scope: scope)
        }
        guard let value = point.recorded else { return notRecordedLine }
        let scope = StatsCopy.seriesScope(point.label)
        guard let previous = point.previous, let previousLabel = point.previousLabel else {
            return StatsCopy.measureUnitLine(measure, value, scope: scope)
        }
        return StatsCopy.selectedBarLine(
            measure, value, scope: scope, previous: previous, previousScope: StatsCopy.seriesScope(previousLabel))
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

    private func chart(_ points: [OverTimePoint]) -> some View {
        let average = OverTimePoint.average(points)
        let highest = points.flatMap { [$0.value, $0.previous ?? 0] }.max() ?? 0
        let notRecorded = notRecordedLine
        let labels = points.map(\.label)
        let named = Set(Self.axisLabels(labels, fitting: axisLabelsThatFit))
        // The bars and the average grow from the baseline as the card draws in.
        let height: Double = drawn ? 1 : 0
        return Chart {
            ForEach(points) { point in
                if let previous = point.previous {
                    BarMark(
                        x: .value(StatsCopy.monthsHeader, point.label), yStart: .value(measureName, 0),
                        yEnd: .value(measureName, Double(previous) * height), width: .ratio(0.8)
                    )
                    .foregroundStyle(Palette.textTertiary)
                    .cornerRadius(2)
                    .accessibilityHidden(true)
                }
                BarMark(
                    x: .value(StatsCopy.monthsHeader, point.label), yStart: .value(measureName, 0),
                    yEnd: .value(measureName, Double(point.value) * height), width: .ratio(0.5)
                )
                .foregroundStyle(
                    selected == nil || selected == point.label ? color : StatsStyle.unselectedBar(color)
                )
                .cornerRadius(2)
                .accessibilityLabel(StatsCopy.seriesName(point.label))
                .accessibilityValue(point.recorded.map { StatsCopy.measureValue(measure, $0) } ?? notRecorded)
            }
            if let average {
                RuleMark(y: .value(measureName, average * height))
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
        .chartYScale(domain: 0...max(Double(highest), average ?? 0, 1))
        .chartYAxis(.hidden)
        .chartXAxis {
            // A tick under every bar, so a bar without a name still reads against its neighbors.
            AxisMarks(values: labels) { value in
                AxisTick(length: 4, stroke: StrokeStyle(lineWidth: 1))
                AxisValueLabel {
                    if let label = value.as(String.self), named.contains(label) {
                        Text(StatsCopy.seriesAxisLabel(label))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                // Takes taps and hover over the plot only; VoiceOver reads the bars underneath.
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                    .gesture(
                        SpatialTapGesture().onEnded { tap in
                            selection.tap(Self.label(at: tap.location, proxy: proxy, in: geometry))
                        }
                    )
                    .onContinuousHover { phase in
                        let label: String? =
                            switch phase {
                            case .active(let location): Self.label(at: location, proxy: proxy, in: geometry)
                            case .ended: nil
                            }
                        // Each move of the pointer reports, but only a new bar redraws the card.
                        if label != selection.hovered { selection.hover(label) }
                    }
                    .accessibilityHidden(true)
            }
        }
        .accessibilityChartDescriptor(OverTimeAudioGraph(measure: measure, points: points))
        .frame(height: chartHeight)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            chartWidth = $0
        }
        // A new measure changes the bars' heights and color together.
        .statsAnimation(reduced: nil, value: measure)
        .statsAnimation(reduced: nil, value: stats.period)
        .statsAnimation(reduced: nil, value: drawn)
        .statsChangeFade(ChartFadeKey(period: stats.period, measure: measure))
    }

    private var measureName: String { StatsCopy.measureLabel(measure) }

    /// How many axis labels sit side by side across the chart at the current text size, before
    /// the chart has a width, 12.
    private var axisLabelsThatFit: Int {
        chartWidth > 0 ? Int(chartWidth / axisLabelRoom) : Self.mostAxisLabels
    }

    /// The two years the bars compare, only when the period holds the year before's bars.
    @ViewBuilder private func legend(_ points: [OverTimePoint]) -> some View {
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

    /// The bar under `location`, a point in the overlay over the whole chart, or nil off the plot.
    private static func label(at location: CGPoint, proxy: ChartProxy, in geometry: GeometryProxy) -> String? {
        guard let plot = proxy.plotFrame else { return nil }
        let frame = geometry[plot]
        guard frame.contains(location) else { return nil }
        return proxy.value(atX: location.x - frame.minX, as: String.self)
    }

    /// The most axis labels the chart shows, so a long All time's labels never crowd each other.
    static let mostAxisLabels = 12

    /// The bars that carry an axis label: every one when they all fit, else an even spread from
    /// the first, so labels never overlap at a large text size or in a narrow chart.
    /// - Parameter fitting: how many labels fit side by side across the chart.
    static func axisLabels(_ labels: [String], fitting: Int) -> [String] {
        let room = max(1, min(fitting, mostAxisLabels))
        let step = max(1, (labels.count + room - 1) / room)
        return labels.enumerated().filter { $0.offset.isMultiple(of: step) }.map(\.element)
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

/// What Over time shows, which fades from one to the next under Reduce Motion.
private struct ChartFadeKey: Hashable {
    let period: Period
    let measure: StatsMeasure
}
