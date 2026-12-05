import CrosstuneDesign
import SwiftUI

/// A measure's values over a period as a smooth line with a light fill under it, baseline at 0.
/// The curve is Fritsch-Carlson monotone cubic interpolation, as on the web, so it never dips below
/// zero or rises above the highest value. The tile around it says the values, so VoiceOver skips it.
/// It grows from the baseline as its card draws in, and moves to new values.
struct Sparkline: View {
    let values: [Double]
    let color: Color

    @Environment(\.statsDrawn) private var drawn

    var body: some View {
        let series = StatsSeries(values: values)
        let height: CGFloat = drawn ? 1 : 0
        ZStack {
            SparklineShape(series: series, height: height, closed: true)
                .fill(StatsStyle.sparklineFill(color))
            SparklineShape(series: series, height: height, closed: false)
                .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .statsAnimation(reduced: nil, value: drawn)
        .statsAnimation(reduced: nil, value: series)
        .accessibilityHidden(true)
    }

    /// One cubic piece of the curve, in value space: x is the value's index, y the value.
    nonisolated struct Segment {
        var start: CGPoint
        var control1: CGPoint
        var control2: CGPoint
        var end: CGPoint
    }

    /// The curve's pieces, one between each pair of neighboring values. Each piece's control points
    /// stay between its two values, which keeps the curve monotone between them.
    nonisolated static func segments(_ values: [Double]) -> [Segment] {
        let count = values.count
        guard count > 1 else { return [] }
        // Points sit one unit apart, so each secant is the difference of its two values.
        let secants = (0..<count - 1).map { values[$0 + 1] - values[$0] }
        var tangents = [Double](repeating: 0, count: count)
        tangents[0] = secants[0]
        tangents[count - 1] = secants[count - 2]
        for index in 1..<count - 1 {
            let before = secants[index - 1]
            let after = secants[index]
            tangents[index] = before * after <= 0 ? 0 : (before + after) / 2
        }
        for index in 0..<count - 1 {
            let secant = secants[index]
            guard secant != 0 else {
                tangents[index] = 0
                tangents[index + 1] = 0
                continue
            }
            let alpha = tangents[index] / secant
            let beta = tangents[index + 1] / secant
            let length = alpha * alpha + beta * beta
            if length > 9 {
                let scale = 3 / length.squareRoot()
                tangents[index] = scale * alpha * secant
                tangents[index + 1] = scale * beta * secant
            }
        }
        return (0..<count - 1).map { index in
            let low = min(values[index], values[index + 1])
            let high = max(values[index], values[index + 1])
            // Rounding can push a control point a hair past its value; the clamp keeps it inside.
            func within(_ y: Double) -> Double { min(max(y, low), high) }
            let x = Double(index)
            return Segment(
                start: CGPoint(x: x, y: values[index]),
                control1: CGPoint(x: x + 1 / 3, y: within(values[index] + tangents[index] / 3)),
                control2: CGPoint(x: x + 2 / 3, y: within(values[index + 1] - tangents[index + 1] / 3)),
                end: CGPoint(x: x + 1, y: values[index + 1]))
        }
    }
}

/// The sparkline's curve scaled into a rect: the line alone, or closed down to the baseline for
/// its fill. All zeros draw a flat line on the baseline.
private struct SparklineShape: Shape {
    var series: StatsSeries
    /// The share of the rect's height the curve rises to, 0 on the baseline.
    var height: CGFloat
    let closed: Bool

    var animatableData: AnimatablePair<CGFloat, StatsSeries> {
        get { AnimatablePair(height, series) }
        set {
            height = newValue.first
            series = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let values = series.values
        guard let first = values.first else { return Path() }
        let highest = values.max() ?? 0
        let yScale = highest > 0 ? rect.height * height / highest : 0
        let xScale = values.count > 1 ? rect.width / Double(values.count - 1) : 0
        func place(_ point: CGPoint) -> CGPoint {
            CGPoint(x: rect.minX + point.x * xScale, y: rect.maxY - point.y * yScale)
        }
        var path = Path()
        path.move(to: place(CGPoint(x: 0, y: first)))
        if values.count == 1 {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - first * yScale))
        }
        for segment in Sparkline.segments(values) {
            path.addCurve(
                to: place(segment.end), control1: place(segment.control1), control2: place(segment.control2))
        }
        if closed {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

/// A series of values that animates value by value, so a chart moves from one period's values to
/// the next. A series longer than the other moves its extra values from or to 0.
nonisolated struct StatsSeries: VectorArithmetic {
    var values: [Double]

    static var zero: Self { Self(values: []) }

    static func + (lhs: Self, rhs: Self) -> Self { combine(lhs, rhs, +) }

    static func - (lhs: Self, rhs: Self) -> Self { combine(lhs, rhs, -) }

    mutating func scale(by rhs: Double) {
        values = values.map { $0 * rhs }
    }

    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }

    private static func combine(_ lhs: Self, _ rhs: Self, _ operation: (Double, Double) -> Double) -> Self {
        let count = max(lhs.values.count, rhs.values.count)
        func value(_ series: Self, _ index: Int) -> Double {
            series.values.indices.contains(index) ? series.values[index] : 0
        }
        return Self(values: (0..<count).map { operation(value(lhs, $0), value(rhs, $0)) })
    }
}
