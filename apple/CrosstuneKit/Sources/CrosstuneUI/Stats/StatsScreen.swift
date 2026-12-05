import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneSync
import CrosstuneVocabulary
import SwiftUI

/// A look back over a period, pushed from the Settings summary row. The period header, the stat
/// tiles, Over time, and counts always show; every other card or block shows only when the period
/// or the catalog holds something for it.
public struct StatsScreen: View {
    @Environment(\.store) private var store
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    /// Kept across a push and back, so the history is pulled once per visit.
    @State private var model: (key: ModelKey, model: StatsModel)?
    private let headsItself: Bool

    public init() {
        headsItself = PageStyle.pageHeadsItself
    }

    /// - Parameter headsItself: Whether the page draws its own title, which a sheet that
    ///   titles it leaves off.
    init(headsItself: Bool) {
        self.headsItself = headsItself
    }

    public var body: some View {
        Group {
            if let model = model?.model, let view = model.view {
                StatsContent(model: model, view: view, headsItself: headsItself)
                    .screenView(.stats)
            } else {
                // Loading is silence.
                Color.clear
            }
        }
        .navigationTitle(StatsCopy.title)
        .task(id: ModelKey(store: store, engine: engine)) {
            let key = ModelKey(store: store, engine: engine)
            guard model?.key != key else { return }
            model = store.map { (key, StatsModel(store: $0, engine: engine)) }
            model?.model.appeared()
        }
    }
}

/// The stats screen pushed over Settings.
struct StatsRoute: Hashable {}

/// One card of the stats screen that follows the period, in the order the screen shows them.
enum PeriodCard: CaseIterable {
    case highlights, activity, whenYouPlay

    /// The cards `stats` holds something for. A card whose data is empty is absent.
    static func shown(_ stats: PeriodStats) -> [PeriodCard] {
        allCases.filter { card in
            switch card {
            case .highlights: !stats.highlights.isEmpty
            case .activity: stats.activity.visible
            case .whenYouPlay: stats.hours != nil && stats.busiestTime != nil
            }
        }
    }
}

/// One block of the stats screen, in the order the screen shows them.
enum StatsBlock: Identifiable {
    case counts
    case keys
    /// A breakdown of one attribute, headed by the label of the catalog filter its values set.
    case values([Stats.Value], facet: CatalogFacet)

    var id: String { header }

    var header: String {
        switch self {
        case .counts: StatsCopy.countsHeader
        case .keys: CatalogFacet.key.label
        case .values(_, let facet): facet.label
        }
    }

    /// The blocks `stats` has something for.
    static func blocks(_ stats: Stats) -> [StatsBlock] {
        let breakdowns = stats.breakdowns
        let tunings = breakdowns.tunings.compactMap { row -> StatsBlock? in
            // An instrument this build cannot name has no catalog filter to open.
            guard Vocabulary.instrumentLabels[row.instrument] != nil else { return nil }
            return .values(row.values, facet: .tuning(row.instrument))
        }
        let values: [StatsBlock] =
            [.values(breakdowns.tuneType, facet: .tuneType)]
            + tunings
            + [
                .values(breakdowns.genre, facet: .genre),
                .values(breakdowns.timeSignature, facet: .timeSignature),
                .values(breakdowns.composer, facet: .composer),
                .values(breakdowns.learnedFrom, facet: .learnedFrom),
            ]
        var blocks: [StatsBlock] = [.counts]
        if !breakdowns.key.isEmpty { blocks.append(.keys) }
        blocks += values.filter {
            if case .values(let values, _) = $0 { !values.isEmpty } else { true }
        }
        return blocks
    }
}

/// The catalog filters a stats value opens with, or nil for a value no filter can hold, which
/// only reads.
enum StatsLink {
    static func value(_ value: String, facet: CatalogFacet) -> [CatalogFacet: String]? { filters([facet: value]) }

    static func key(_ key: String) -> [CatalogFacet: String]? { filters([.key: key]) }

    static func keyMode(key: String, mode: String) -> [CatalogFacet: String]? { filters([.key: key, .mode: mode]) }

    private static func filters(_ facets: [CatalogFacet: String]) -> [CatalogFacet: String]? {
        facets.allSatisfy { CatalogSearch.isFilterValue($0.value, for: $0.key) } ? facets : nil
    }
}

/// Opens the Catalog at its root showing exactly the tunes a stats value counted: that filter
/// alone, every other filter and the search cleared. The Settings stack keeps the stats screen
/// for the way back.
@MainActor
struct CatalogTapThrough {
    let catalog: CatalogModel
    let showRoot: MenuAction

    func callAsFunction(_ facets: [CatalogFacet: String]) {
        catalog.replaceFilters(with: CatalogFilters(facets: facets))
        catalog.query = ""
        showRoot()
    }
}

private struct StatsContent: View {
    let model: StatsModel
    let view: StatsView
    let headsItself: Bool

    var body: some View {
        ScrollView {
            StatsDocument(model: model, view: view, headsItself: headsItself)
                .frame(maxWidth: PageStyle.pageMaxWidth, alignment: .leading)
                .padding(margins)
                .frame(maxWidth: .infinity)
        }
        .pageBackground()
    }

    /// A sheet's margins under a sheet's title, or the page's own.
    private var margins: EdgeInsets {
        #if os(macOS)
            if !headsItself {
                return EdgeInsets(
                    top: 4, leading: MacStyle.sheetMargin, bottom: MacStyle.sheetMargin, trailing: MacStyle.sheetMargin)
            }
        #endif
        let margin = PageStyle.pageMargin
        return EdgeInsets(top: margin, leading: margin, bottom: margin, trailing: margin)
    }
}

/// The stats as a document: one plain section per block, laid out at its full height so a
/// snapshot can draw it without the scroll view.
struct StatsDocument: View {
    let model: StatsModel
    let view: StatsView
    var headsItself = PageStyle.pageHeadsItself

    @Environment(CatalogModel.self) private var catalog: CatalogModel?
    @Environment(\.openCatalogRoot) private var openCatalogRoot
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    /// The breakdown blocks, by id, opened past their first rows.
    @State private var expanded: Set<String> = []

    /// Nil outside the shell, as in the Mac Settings window, where values only count.
    private var tapThrough: CatalogTapThrough? {
        guard let catalog, let openCatalogRoot else { return nil }
        return CatalogTapThrough(catalog: catalog, showRoot: openCatalogRoot)
    }

    /// An iPhone or a compact iPad window, where Highlights scroll and Activity shows months.
    private var compact: Bool {
        #if os(iOS)
            sizeClass == .compact
        #else
            false
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PageStyle.sectionGap) {
            if headsItself {
                Text(StatsCopy.title)
                    .font(PageStyle.pageTitle)
                    .tracking(PageStyle.pageTitleTracking)
                    .accessibilityAddTraits(.isHeader)
            }
            if let periodStats = model.periodStats {
                PeriodHeader(model: model, overview: view.overview, today: view.today, stats: periodStats)
                StatTiles(model: model, overview: view.overview, today: view.today, stats: periodStats)
                OverTimeChart(model: model, overview: view.overview, today: view.today, stats: periodStats)
                ForEach(PeriodCard.shown(periodStats), id: \.self) { card in
                    periodCard(card, stats: periodStats)
                }
            }
            ForEach(StatsBlock.blocks(view.stats)) { block in
                section(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func periodCard(_ card: PeriodCard, stats: PeriodStats) -> some View {
        switch card {
        case .highlights:
            HighlightsRow(model: model, view: view, stats: stats, compact: compact)
        case .activity:
            ActivityCard(model: model, activity: stats.activity, today: view.today, compact: compact)
        case .whenYouPlay:
            if let hours = stats.hours, let busiest = stats.busiestTime {
                WhenYouPlayCard(hours: hours, busiest: busiest)
                    // A new period starts with no hour selected.
                    .id(stats.period)
            }
        }
    }

    @ViewBuilder private func section(_ block: StatsBlock) -> some View {
        let stats = view.stats
        switch block {
        case .counts:
            PageSection(block.header) { countsBlock(stats.counts) }
        case .keys:
            PageSection(block.header) {
                KeyGridView(rows: stats.breakdowns.key, open: tapThrough)
            }
        case .values(let values, let facet):
            PageSection(block.header) { breakdown(id: block.id, values, facet: facet) }
        }
    }

    /// Lists, recordings, and links, then scans when there are any, on one line.
    static func countsLine(_ counts: Stats.Counts) -> String {
        let parts =
            [
                (StatsCopy.listsLabel, counts.lists), (StatsCopy.recordingsLabel, counts.recordings),
                (StatsCopy.linksLabel, counts.links),
            ]
            .map { "\($0.0) \(groupedThousands($0.1))" }
            + (counts.scans > 0 ? [StatsCopy.scansLine(scans: counts.scans, tunes: counts.scanTunes)] : [])
        return parts.joined(separator: " · ")
    }

    private func countsBlock(_ counts: Stats.Counts) -> some View {
        let byStatus = StatusBar.byStatus(counts)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(groupedThousands(counts.tunes))
                    .font(.platform(.title2, mac: .readout).weight(.semibold))
                    .monospacedDigit()
                Text(StatsCopy.tunesLabel)
                    .font(PageStyle.body)
                    .foregroundStyle(.textSecondary)
            }
            .accessibilityElement(children: .combine)
            // The rows under it say each count, so the bar would say them twice.
            StatusBar(counts: byStatus)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Vocabulary.statuses, id: \.self) { status in
                    HStack(spacing: 8) {
                        // The word beside it names the status.
                        StatusGlyph(status)
                            .accessibilityHidden(true)
                        Text(StatusStyle.label(status))
                        Spacer(minLength: 8)
                        Text(groupedThousands(byStatus[status] ?? 0)).monospacedDigit()
                    }
                    .font(PageStyle.body)
                    .accessibilityElement(children: .combine)
                }
            }
            Text(Self.countsLine(counts))
                .font(PageStyle.body)
                .monospacedDigit()
            if counts.archived > 0 {
                Text(StatsCopy.archivedLine(counts.archived))
                    .font(PageStyle.secondary)
                    .foregroundStyle(.textSecondary)
            }
        }
    }

    @ViewBuilder private func breakdown(id: String, _ values: [Stats.Value], facet: CatalogFacet) -> some View {
        let isOpen = expanded.contains(id)
        let parts = StatsBreakdown.visible(values, expanded: isOpen)
        let peak = values.map(\.count).max() ?? 0
        VStack(alignment: .leading, spacing: 0) {
            ForEach(parts.shown, id: \.value) { value in
                valueRow(value, max: peak, facet: facet)
            }
            if parts.hidden > 0 {
                Button(StatsCopy.showAll(values.count)) { expanded.insert(id) }
                    .buttonStyle(.text)
            }
        }
    }

    @ViewBuilder private func valueRow(_ value: Stats.Value, max: Int, facet: CatalogFacet) -> some View {
        if let tapThrough, let link = StatsLink.value(value.value, facet: facet) {
            Button {
                tapThrough(link)
            } label: {
                ShareBarRow(value: value, max: max, link: true)
            }
            .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.pressedOpacity))
        } else {
            ShareBarRow(value: value, max: max, link: false)
        }
    }
}

/// Keys down, modes across. A key's own control filters by the key alone, with its total; a
/// cell filters by the key and the mode together. Without `open` the grid only reads.
struct KeyGridView: View {
    let rows: [Stats.KeyRow]
    let open: CatalogTapThrough?

    @Environment(\.inPadSplit) private var inPadSplit

    /// Whether the grid spreads across the row rather than hugging its leading edge. The iPad's
    /// detail column has room for it.
    nonisolated static func spreads(inPadSplit: Bool) -> Bool {
        PageStyle.keyGridSpreads || inPadSplit
    }

    private var spreads: Bool { Self.spreads(inPadSplit: inPadSplit) }

    /// The modes some tune in a key holds, in vocabulary order, then any this build does not know.
    private var modes: [String] {
        let used = Set(rows.flatMap { $0.modes.map(\.value) })
        return Vocabulary.modes.filter(used.contains) + used.subtracting(Vocabulary.modes).sorted()
    }

    var body: some View {
        Group {
            if spreads {
                ViewThatFits(in: .horizontal) {
                    grid.frame(maxWidth: .infinity)
                    scrolling
                }
            } else {
                scrolling
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(StatsCopy.keyGridCaption)
    }

    /// Five or six modes outgrow a phone's row, so the grid scrolls sideways rather than clip.
    private var scrolling: some View {
        ScrollView(.horizontal) { grid }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private var grid: some View {
        let modes = modes
        return Grid(alignment: .center, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                Text(CatalogFacet.key.label)
                    .gridColumnAlignment(.leading)
                ForEach(modes, id: \.self) { mode in
                    Text(StatsCopy.modeColumns[mode] ?? mode)
                        .accessibilityLabel(mode)
                }
            }
            .font(.platform(.footnote))
            .foregroundStyle(.textSecondary)
            ForEach(rows, id: \.key) { row in
                GridRow {
                    cell(
                        StatsCopy.keyCellLabel(row.key, row.count), facets: StatsLink.key(row.key), alignment: .leading
                    ) {
                        HStack(spacing: 8) {
                            KeyPill(row.key, size: .compact)
                            Text(groupedThousands(row.count))
                        }
                    }
                    ForEach(modes, id: \.self) { mode in
                        if let n = row.modes.first(where: { $0.value == mode })?.count {
                            cell(
                                StatsCopy.keyModeCellLabel(row.key, mode, n),
                                facets: StatsLink.keyMode(key: row.key, mode: mode)
                            ) {
                                Text(groupedThousands(n))
                            }
                        } else {
                            Color.clear.frame(width: 1, height: 1)
                        }
                    }
                }
                .monospacedDigit()
            }
        }
    }

    @ViewBuilder private func cell(
        _ label: String, facets: [CatalogFacet: String]?, alignment: Alignment = .center,
        @ViewBuilder content: () -> some View
    ) -> some View {
        let spreads = spreads
        let content = content()
            .frame(
                minWidth: minimumTapTarget, maxWidth: spreads ? .infinity : nil, minHeight: minimumTapTarget,
                alignment: spreads ? alignment : .center)
        if let open, let facets {
            Button {
                open(facets)
            } label: {
                content.contentShape(.rect)
            }
            .buttonStyle(.labelOnly)
            .accessibilityLabel(label)
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
        }
    }
}
