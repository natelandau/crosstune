import CrosstuneDesign
import SwiftUI

extension PlanSheet {
    /// What one plan holds of a feature.
    enum Cell: Equatable {
        case included
        /// How much of it, such as "3 GB".
        case value(String)
    }

    /// One row of the comparison.
    struct Feature: Equatable {
        let title: String
        let free: Cell
        let premium: Cell
        /// The SF Symbol beside it, the included list's own where the two overlap.
        let symbol: String
    }

    /// What each plan holds. `recordingLimit` is how many recordings the free plan plays.
    nonisolated static func comparison(recordingLimit: Int) -> [Feature] {
        [
            Feature(title: PlanText.featureCatalog, free: .included, premium: .included, symbol: "music.note.list"),
            Feature(title: PlanText.featureScans, free: .included, premium: .included, symbol: "doc.richtext"),
            Feature(
                title: PlanText.featureSpeedAndPitch, free: .included, premium: .included,
                symbol: "gauge.with.dots.needle.33percent"),
            Feature(title: PlanText.featureLoops, free: .included, premium: .included, symbol: "repeat"),
            Feature(
                title: PlanText.featureIsolation, free: .included, premium: .included, symbol: "slider.horizontal.3"),
            Feature(title: PlanText.featureTuner, free: .included, premium: .included, symbol: "tuningfork"),
            Feature(
                title: PlanText.featureRecordings, free: .value(String(recordingLimit)),
                premium: .value(PlanText.recordingsUnlimited), symbol: "record.circle"),
            Feature(
                title: PlanText.featureSyncedStorage, free: .value(PlanText.storageFree),
                premium: .value(PlanText.storagePremium), symbol: "icloud"),
        ]
    }
}

/// Free beside Premium, a row per feature. Premium's header is a brand-colored tab over a column in
/// the strong tint, its checks and values in `Palette.onTint`. The tint is one band behind every
/// row, so the dividers cross it rather than cut it into blocks.
struct PlanComparison: View {
    /// What VoiceOver reads for a check.
    nonisolated static let includedLabel = "Included"

    let recordingLimit: Int

    /// The card's edge above the tab, so the tab's rounded top reads as a tab.
    private static let tabInset: CGFloat = 8
    private static let titleInset: CGFloat = 12
    private static let titleSpacing: CGFloat = 10
    private static let titleFont = Font.platform(.subheadline, mac: .body)
    /// The tab's outline, which the tint band behind it shares so no corner shows past it.
    private static let tabShape = UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Grows with the text, so a value keeps one line at large sizes.
    @ScaledMetric(relativeTo: .subheadline) private var fullColumnWidth: CGFloat = 84
    @ScaledMetric(relativeTo: .subheadline) private var tileSide: CGFloat = 26
    @State private var tableWidth: CGFloat?
    /// The width of the widest word in a feature's title.
    @State private var widestWord: CGFloat = 0
    /// The Premium column as laid out at the accessibility text sizes, where its words set its width.
    @State private var premiumWidth: CGFloat?

    var body: some View {
        VStack(spacing: 0) {
            header
            ForEach(PlanSheet.comparison(recordingLimit: recordingLimit), id: \.title) { feature in
                PlanDivider()
                row(feature)
            }
        }
        .background(alignment: .trailing) {
            premiumTint
                .clipShape(Self.tabShape)
                .frame(width: bandWidth)
                .padding(.top, Self.tabInset)
        }
        .background { titleWords }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { tableWidth = $0 }
        .planCard()
    }

    /// Narrower than the full width only where a title would break in the middle of a word.
    private var columnWidth: CGFloat {
        guard let tableWidth, !dynamicTypeSize.isAccessibilitySize else { return fullColumnWidth }
        let titleWidth = Self.titleInset + tileSide + Self.titleSpacing + widestWord.rounded(.up)
        return min(fullColumnWidth, max(0, (tableWidth - titleWidth) / 2))
    }

    /// The width of the tint behind the Premium column. Taken from `columnWidth` where that depends on
    /// a measurement, since SwiftUI can drop a measurement that follows from another one.
    private var bandWidth: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? premiumWidth ?? columnWidth : columnWidth
    }

    /// Every word of the titles on a line of its own, to measure the widest.
    private var titleWords: some View {
        let titles = PlanSheet.comparison(recordingLimit: recordingLimit).map(\.title)
        return Text(titles.joined(separator: " ").replacing(" ", with: "\n"))
            .font(Self.titleFont)
            .fixedSize()
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { widestWord = $0 }
            .hidden()
    }

    private var premiumTint: Color {
        Palette.tintStrong(scheme)
    }

    private var header: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Text(PlanText.compareFree)
                .foregroundStyle(Palette.textSecondary)
                .modifier(ComparisonColumn(width: columnWidth, premium: false))
                .padding(.vertical, 6)
            Text(PlanText.comparePremium)
                .foregroundStyle(Palette.onBrand)
                .modifier(ComparisonColumn(width: columnWidth, premium: true))
                .padding(.vertical, 6)
                .background(Palette.brand, in: Self.tabShape)
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.width
                } action: { width in
                    premiumWidth = width
                }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .font(.platform(.footnote).weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Self.tabInset)
        // Each row names its columns for VoiceOver.
        .accessibilityHidden(true)
    }

    /// A feature beside its two cells, or at the accessibility text sizes, where the columns leave
    /// the title too narrow to read, the title across the card over its cells.
    @ViewBuilder
    private func row(_ feature: PlanSheet.Feature) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 0) {
                featureTitle(feature)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Self.titleInset)
                    .padding(.vertical, 8)
                    // Covers the Premium band, so the title reads on the card's own fill.
                    .background(Palette.groupedSurface)
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    cells(feature)
                }
                .padding(.vertical, 8)
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: 0) {
                featureTitle(feature)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, Self.titleInset)
                    .padding(.vertical, 8)
                cells(feature)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }

    private func featureTitle(_ feature: PlanSheet.Feature) -> some View {
        HStack(spacing: Self.titleSpacing) {
            FeatureTile(symbol: feature.symbol, side: tileSide, font: .platform(.footnote).weight(.semibold))
            Text(feature.title)
                .font(Self.titleFont)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func cells(_ feature: PlanSheet.Feature) -> some View {
        cell(feature.free, column: PlanText.compareFree, premium: false)
            .modifier(ComparisonColumn(width: columnWidth, premium: false))
            .frame(maxHeight: .infinity)
        cell(feature.premium, column: PlanText.comparePremium, premium: true)
            .modifier(ComparisonColumn(width: columnWidth, premium: true))
            .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private func cell(_ cell: PlanSheet.Cell, column: String, premium: Bool) -> some View {
        let color = premium ? AnyShapeStyle(Palette.onTint(scheme)) : AnyShapeStyle(Palette.textSecondary)
        let valueColor = color
        switch cell {
        case .included:
            // The checkmark symbol carries the selected trait, and nothing here is a choice, so the
            // label is on an element around the hidden image.
            ZStack {
                Image(systemName: "checkmark")
                    .font(.platform(.subheadline).weight(.semibold))
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(column), \(Self.includedLabel)")
        case .value(let amount):
            Text(amount)
                .font(.platform(.footnote).weight(premium ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.center)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.5)
                .accessibilityLabel("\(column), \(amount)")
        }
    }
}

/// A Free or Premium column: `width` wide while the row has room, and narrower at the largest
/// text sizes, where two scaled columns would push the table past the screen's edge. There the
/// Premium column is never narrower than its widest word, and the Free column's text wraps in
/// the room left.
private struct ComparisonColumn: ViewModifier {
    let width: CGFloat
    let premium: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        if premium && dynamicTypeSize.isAccessibilitySize {
            ZStack {
                // In every row, so the column has one width from the header down.
                widestWords
                content.fixedSize(horizontal: true, vertical: false)
            }
            .frame(idealWidth: width, maxWidth: width)
        } else {
            content.frame(minWidth: 0, idealWidth: width, maxWidth: width)
        }
    }

    private var widestWords: some View {
        VStack {
            Text(PlanText.comparePremium)
            Text(PlanText.recordingsUnlimited)
        }
        .font(.platform(.footnote).weight(.semibold))
        .fixedSize()
        .frame(height: 0)
        .hidden()
    }
}

/// A feature's symbol on an accent-tinted tile, as the comparison and the included list draw it.
/// The glyph takes the set filter's label color, which holds 3:1 on the tint in each appearance.
/// On the Mac the `.standard` tile is a field with the glyph in secondary text, since accent
/// never sits on a glyph at rest.
struct FeatureTile: View {
    enum Fill {
        /// The platform's own tile: the tint on iPhone and iPad, a field on the Mac.
        case standard
        /// The tint on every platform, for a tile that leads a feature's title, not a row's.
        case tint
    }

    let symbol: String
    let side: CGFloat
    let font: Font
    var fill: Fill = .standard
    /// Nil for a quarter of `side`.
    var cornerRadius: CGFloat?

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let (glyph, background) = colors
        Image(systemName: symbol)
            .font(font)
            .foregroundStyle(glyph)
            .frame(width: side, height: side)
            .background(background, in: RoundedRectangle(cornerRadius: cornerRadius ?? side * 0.25))
            .accessibilityHidden(true)
    }

    private var colors: (glyph: Color, fill: Color) {
        #if os(macOS)
            if fill == .standard { return (Palette.textSecondary, Palette.field) }
        #endif
        return (Palette.onTint(scheme), Palette.tint(scheme))
    }
}

/// The Plan sheet's inset card: the grouped row fill on iPhone and iPad, and `surface` with no
/// stroke on the Mac.
private struct PlanCard: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
            content
                .background(Palette.surface, in: .rect(cornerRadius: MacForm.cardRadius))
                .clipShape(.rect(cornerRadius: MacForm.cardRadius))
                .macSurfaceContainer()
        #else
            content
                .background(Palette.groupedSurface)
                .clipShape(RoundedRectangle(cornerRadius: ControlMetrics.containerRadius))
        #endif
    }
}

/// A rule between a plan card's rows: the Mac's hairline, the system divider elsewhere.
struct PlanDivider: View {
    var body: some View {
        #if os(macOS)
            Rectangle().fill(Palette.border).frame(height: 1)
        #else
            Divider()
        #endif
    }
}

extension View {
    func planCard() -> some View {
        modifier(PlanCard())
    }

    #if os(macOS)
        /// A row's inset and height in a Mac plan card, as a form card's rows have. A button fits
        /// the row's height, so a Manage… that arrives late never grows a fitted sheet.
        func macPlanRow() -> some View {
            padding(.horizontal, MacForm.textInset)
                .padding(.vertical, 4)
                .frame(minHeight: MacForm.rowMinHeight)
        }
    #endif

    /// The Plan sheet's background: the grouped background on iPhone and iPad, as Settings draws
    /// it, so the cards contrast in both appearances. The Mac keeps the sheet's own background.
    func planBackground() -> some View {
        #if os(macOS)
            self
        #else
            background(Palette.groupedBackground.ignoresSafeArea())
        #endif
    }
}
