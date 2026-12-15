import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// One row of a ranked stats section (Most played, a breakdown, Played with, Places, a How you play
/// list): a leading mark, the name, a bar as long as the row's share of the top row or marking a
/// range on a fixed track, and the value. A row that opens something is wrapped in a button by its
/// caller.
struct RankedRow<Mark: View>: View {
    private let name: String
    private let value: String
    /// Where the bar starts and ends on the row's track, each from 0 to 1.
    private let bar: ClosedRange<Double>
    /// A range is never shorter than the bar is tall, so a range with no change still marks its
    /// place on the track.
    private let isRange: Bool
    private let barColor: Color
    private let label: String
    private let mark: Mark

    @Environment(\.spacing) private var spacing
    @Environment(\.statsDrawn) private var drawn

    /// - Parameters:
    ///   - value: The value as the row shows it, such as `14 recordings` or `3 h 12 m`.
    ///   - amount: The number the bar measures, against `top`, the first row's.
    ///   - label: What VoiceOver reads for the row, when `name, value` would not say what the
    ///     value counts, such as a bare number.
    ///   - mark: A key chip, an initial, or a pin. The name beside it says what it is, so
    ///     VoiceOver skips it.
    init(
        _ name: String, value: String, amount: Int, top: Int, barColor: Color, label: String? = nil,
        @ViewBuilder mark: () -> Mark
    ) {
        self.init(
            name, value: value, bar: 0...Self.share(count: amount, max: top), isRange: false, barColor: barColor,
            label: label, mark: mark)
    }

    /// - Parameters:
    ///   - bar: Where the bar starts and ends on the row's track, each from 0 to 1.
    ///   - isRange: Whether the bar marks a range on a fixed track, which keeps a mark the bar's
    ///     height long for a range with no length.
    init(
        _ name: String, value: String, bar: ClosedRange<Double>, isRange: Bool, barColor: Color, label: String? = nil,
        @ViewBuilder mark: () -> Mark
    ) {
        self.name = name
        self.value = value
        self.bar = bar.clamped(to: 0...1)
        self.isRange = isRange
        self.barColor = barColor
        self.label = label ?? "\(name), \(value)"
        self.mark = mark()
    }

    var body: some View {
        HStack(spacing: spacing(10)) {
            mark.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: spacing(4)) {
                HStack(alignment: .firstTextBaseline, spacing: spacing(8)) {
                    Text(name)
                        .contentMask()
                        .font(PageStyle.body)
                        .foregroundStyle(.textPrimary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(value)
                        .font(PageStyle.body)
                        .monospacedDigit()
                        .foregroundStyle(.textSecondary)
                }
                // The bar grows from its start as the card draws in, and to a new length.
                GeometryReader { proxy in
                    let width = proxy.size.width
                    let length = max(width * (bar.upperBound - bar.lowerBound), isRange ? Self.barHeight : 0)
                    Capsule()
                        .fill(barColor)
                        .frame(width: length * (drawn ? 1 : 0))
                        .offset(x: max(min(width * bar.lowerBound, width - length), 0))
                        .statsAnimation(reduced: nil, value: drawn)
                        .statsAnimation(reduced: nil, value: bar)
                        .statsChangeFade(bar)
                }
                .frame(height: Self.barHeight)
            }
        }
        .frame(minHeight: PageStyle.minTarget)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private static var barHeight: CGFloat { 4 }

    /// The bar's fraction of the row: `count` over `max`, within 0 to 1, and 0 when `max` is 0.
    nonisolated static func share(count: Int, max: Int) -> Double {
        guard max > 0 else { return 0 }
        return (Double(count) / Double(max)).clamped(min: 0, max: 1)
    }
}
