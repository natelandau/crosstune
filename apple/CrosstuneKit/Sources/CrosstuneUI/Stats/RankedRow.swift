import CrosstuneDesign
import SwiftUI

/// One row of a ranked stats section (Most played, a breakdown, Played with, Places): a leading
/// mark, the name, a bar as long as the row's share of the top row, and the value. A row that
/// opens something is wrapped in a button by its caller.
struct RankedRow<Mark: View>: View {
    private let name: String
    private let value: String
    private let share: Double
    private let barColor: Color
    private let mark: Mark

    @Environment(\.spacing) private var spacing

    /// - Parameters:
    ///   - value: The value as the row shows it, such as `14 recordings` or `3 h 12 m`.
    ///   - amount: The number the bar measures, against `top`, the first row's.
    ///   - mark: A key chip, an initial, or a pin. The name beside it says what it is, so
    ///     VoiceOver skips it.
    init(
        _ name: String, value: String, amount: Int, top: Int, barColor: Color, @ViewBuilder mark: () -> Mark
    ) {
        self.name = name
        self.value = value
        share = ShareBarRow.share(count: amount, max: top)
        self.barColor = barColor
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
                GeometryReader { proxy in
                    Capsule()
                        .fill(barColor)
                        .frame(width: proxy.size.width * share)
                }
                .frame(height: 4)
            }
        }
        .frame(minHeight: PageStyle.minTarget)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(value)")
    }
}
