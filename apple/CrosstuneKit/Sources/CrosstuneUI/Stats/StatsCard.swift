import CrosstuneDesign
import SwiftUI

/// The card every stats section from Over time down draws, so the page reads as one system: an
/// icon in a tinted square and the section's name, a headline that states the finding, a line
/// for its unit or scope when it needs one, then the chart.
struct StatsCard<Controls: View, Content: View>: View {
    private let title: String
    private let systemImage: String
    private let color: Palette.StatsColor?
    private let headline: Text?
    private let headlineCount: Double?
    private let line: String?
    private let reservesLine: Bool
    private let controls: Controls
    private let content: Content

    @Environment(\.spacing) private var spacing
    @Environment(\.statsCardFillsRow) private var fillsRow

    /// - Parameters:
    ///   - color: The section's measure color, or nil for a neutral icon square.
    ///   - headlineCount: The number the headline shows, so its digits roll when it changes; nil
    ///     for a headline of words.
    ///   - controls: Sits between the name and the headline, such as a measure picker.
    ///   - reservesLine: Keeps the line's height while it is nil, for a line that comes and goes
    ///     with a selection, so the chart under it stays put.
    init(
        _ title: String, systemImage: String, color: Palette.StatsColor?, headline: Text? = nil,
        headlineCount: Double? = nil, line: String? = nil, reservesLine: Bool = false,
        @ViewBuilder controls: () -> Controls,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.color = color
        self.headline = headline
        self.headlineCount = headlineCount
        self.line = line
        self.reservesLine = reservesLine
        self.controls = controls()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing(12)) {
            HStack(spacing: spacing(8)) {
                StatsIconSquare(systemImage: systemImage, color: color)
                Text(title)
                    .font(PageStyle.secondary.weight(.semibold))
                    .foregroundStyle(.textSecondary)
                    .accessibilityAddTraits(.isHeader)
            }
            controls
            if headline != nil || line != nil || reservesLine {
                VStack(alignment: .leading, spacing: spacing(2)) {
                    if let headline {
                        let styled = headline.font(.platform(.title2, mac: .readout).weight(.semibold))
                        if let headlineCount {
                            styled.statsCount(headlineCount)
                        } else {
                            styled
                        }
                    }
                    if let line {
                        Text(line)
                            .font(PageStyle.secondary)
                            .monospacedDigit()
                            .foregroundStyle(.textSecondary)
                    } else if reservesLine {
                        Text(verbatim: " ").font(PageStyle.secondary).hidden()
                    }
                }
                .accessibilityElement(children: .combine)
            }
            content
        }
        .padding(PageStyle.startCardPadding)
        .frame(maxWidth: .infinity, maxHeight: fillsRow ? .infinity : nil, alignment: .topLeading)
        .background(Palette.surface, in: .rect(cornerRadius: PageStyle.surfaceRadius))
    }
}

extension EnvironmentValues {
    /// Whether a stats card stretches to the height it is offered, so two cards side by side in a
    /// row of columns end level.
    @Entry var statsCardFillsRow = false
}

extension StatsCard where Controls == EmptyView {
    init(
        _ title: String, systemImage: String, color: Palette.StatsColor?, headline: Text? = nil,
        line: String? = nil, reservesLine: Bool = false, @ViewBuilder content: () -> Content
    ) {
        self.init(
            title, systemImage: systemImage, color: color, headline: headline, line: line,
            reservesLine: reservesLine, controls: { EmptyView() }, content: content)
    }
}

/// A section's or a measure's icon in a square tinted with its color. The name beside it says
/// what it is, so VoiceOver skips it.
struct StatsIconSquare: View {
    let systemImage: String
    /// Nil draws the icon in secondary text on its tint.
    let color: Palette.StatsColor?

    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .footnote) private var side: CGFloat = 24

    var body: some View {
        let tone = color.map { Palette.stats($0, scheme: scheme) } ?? Palette.textSecondary
        Image(systemName: systemImage)
            .font(.platform(.footnote).weight(.semibold))
            .foregroundStyle(tone)
            .frame(width: side, height: side)
            .background(StatsStyle.iconSquare(tone), in: .rect(cornerRadius: side / 4))
            .accessibilityHidden(true)
    }
}
