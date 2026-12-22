import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneSync
import CrosstuneVocabulary
import SwiftUI

/// A look back over a period, pushed from the Settings summary row. The period header, the stat
/// tiles, Over time, and the Catalog card always show; every other card shows only when the period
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

/// One section of the stats screen after the Over time chart, in the order the screen shows them.
enum StatsSection: Hashable {
    case highlights, activity, whenYouPlay, mostPlayed, howYouPlay, catalog, keys
    /// A breakdown of one attribute, headed by the label of the catalog filter its values set.
    case breakdown(CatalogFacet)
    case playedWith, places

    /// The sections `stats`, `play`, and today's `catalog` hold something for. A section whose
    /// data is empty is absent; Catalog always shows.
    static func shown(_ stats: PeriodStats, play: PlayStats, catalog: Stats) -> [StatsSection] {
        let breakdowns = catalog.breakdowns
        // An instrument this build cannot name has no catalog filter to open.
        let tunings = breakdowns.tunings.map(\.instrument).filter(Vocabulary.instruments.contains)
        let facets: [CatalogFacet] =
            [.tuneType] + tunings.map(CatalogFacet.tuning) + [.genre, .timeSignature, .composer, .learnedFrom]
        var sections: [StatsSection] = []
        if !stats.highlights.isEmpty { sections.append(.highlights) }
        if stats.activity.visible { sections.append(.activity) }
        if stats.hours != nil && stats.busiestTime != nil { sections.append(.whenYouPlay) }
        if !MostPlayedRankings.of(stats, play: play).isEmpty {
            sections.append(.mostPlayed)
        }
        // A period where the musician used no tool of the player has no headline and no tile.
        if StatsCopy.howYouPlayHeadline(play) != nil { sections.append(.howYouPlay) }
        sections.append(.catalog)
        if !breakdowns.key.isEmpty { sections.append(.keys) }
        sections += facets.filter { !values(of: $0, in: breakdowns).isEmpty }.map(StatsSection.breakdown)
        if !stats.players.isEmpty { sections.append(.playedWith) }
        if !stats.places.isEmpty { sections.append(.places) }
        return sections
    }

    /// Whether the section spans both columns at regular width.
    var spansColumns: Bool {
        self == .highlights || self == .activity
    }

    /// A breakdown's values from today's catalog.
    static func values(of facet: CatalogFacet, in breakdowns: Stats.Breakdowns) -> [Stats.Value] {
        switch facet {
        case .tuneType: breakdowns.tuneType
        case .genre: breakdowns.genre
        case .timeSignature: breakdowns.timeSignature
        case .composer: breakdowns.composer
        case .learnedFrom: breakdowns.learnedFrom
        case .tuning(let instrument): breakdowns.tunings.first { $0.instrument == instrument }?.values ?? []
        case .key, .mode: []
        }
    }
}

/// The catalog filters a stats value opens with, or nil for a value no filter can hold, which
/// only reads.
enum StatsLink {
    /// Facets whose stats rows only read: the page lists them but never opens the catalog at them.
    private static let readOnlyFacets: Set<CatalogFacet> = [.timeSignature, .learnedFrom]

    static func value(_ value: String, facet: CatalogFacet) -> [CatalogFacet: String]? {
        readOnlyFacets.contains(facet) ? nil : filters([facet: value])
    }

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
        show(CatalogFilters(facets: facets))
    }

    /// Opens the Catalog showing only the tunes with `status`.
    func callAsFunction(status: String) {
        show(CatalogFilters(status: status))
    }

    private func show(_ filters: CatalogFilters) {
        catalog.replaceFilters(with: filters)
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
                .frame(maxWidth: PageStyle.pageWideMaxWidth, alignment: .leading)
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

/// The stats as a document: the period header, the tiles, and Over time, then a card per section,
/// laid out at its full height so a snapshot can draw it without the scroll view. When the page is
/// wide enough, the cards after Activity sit in two columns.
struct StatsDocument: View {
    let model: StatsModel
    let view: StatsView
    var headsItself = PageStyle.pageHeadsItself

    @Environment(CatalogModel.self) private var catalog: CatalogModel?
    @Environment(\.openCatalogRoot) private var openCatalogRoot
    @Environment(\.spacing) private var spacing
    /// The breakdowns opened past their first rows. Kept here so a card that moves to another
    /// row of the columns stays open.
    // periphery:ignore - read only as a $ binding
    @State private var expanded: Set<StatsSection> = []
    /// The cards that have drawn in. Kept here so a card that moves to another row of the
    /// columns does not draw in again.
    @State private var drawIn = StatsDrawInState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The columns the cards after Activity sit in, from the width the page lays its cards out in.
    @State private var columnCount = 1
    /// The narrowest a card's column may be before the cards stack in one column.
    @ScaledMetric(relativeTo: .body) private var minimumColumnWidth = PageStyle.cardColumnMinWidth

    /// Nil outside the shell, as in the Mac Settings window, where values only count.
    private var tapThrough: CatalogTapThrough? {
        guard let catalog, let openCatalogRoot else { return nil }
        return CatalogTapThrough(catalog: catalog, showRoot: openCatalogRoot)
    }

    /// A page too narrow for two columns, where Highlights scroll and Activity shows months. By
    /// width, so a regular-width split view's narrow detail column or a Mac sheet reads the same
    /// as an iPhone.
    private var compact: Bool { columnCount == 1 }

    private var columnSpacing: CGFloat { spacing(16) }

    var body: some View {
        let minimumColumnWidth = self.minimumColumnWidth
        let columnSpacing = self.columnSpacing
        VStack(alignment: .leading, spacing: PageStyle.sectionGap) {
            if headsItself {
                Text(StatsCopy.title)
                    .pageTitleFont()
                    .accessibilityAddTraits(.isHeader)
            }
            if let periodStats = model.periodStats, let playStats = model.playStats,
                let periodStatsID = model.periodStatsID
            {
                PeriodHeader(model: model, overview: view.overview, today: view.today, stats: periodStats)
                StatTiles(model: model, overview: view.overview, today: view.today, stats: periodStats)
                    .drawsIn(.tiles, state: drawIn, reduceMotion: reduceMotion)
                OverTimeChart(model: model, overview: view.overview, today: view.today, stats: periodStats)
                    .drawsIn(.overTime, state: drawIn, reduceMotion: reduceMotion)
                sections(
                    StatsSection.shown(periodStats, play: playStats, catalog: view.stats), stats: periodStats,
                    play: playStats, id: periodStatsID)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Int.self) {
            Self.columnCount(width: $0.size.width, minimumColumnWidth: minimumColumnWidth, spacing: columnSpacing)
        } action: {
            columnCount = $0
        }
    }

    /// The columns the cards after Activity sit in: two when both fit at `minimumColumnWidth`
    /// with `spacing` between them, else one. By the width the page has, so a narrow sheet or
    /// split view stacks the cards whatever the platform.
    nonisolated static func columnCount(width: CGFloat, minimumColumnWidth: CGFloat, spacing: CGFloat) -> Int {
        width >= minimumColumnWidth * 2 + spacing ? 2 : 1
    }

    @ViewBuilder private func sections(
        _ shown: [StatsSection], stats: PeriodStats, play: PlayStats, id: PeriodStatsID
    ) -> some View {
        if compact {
            ForEach(shown, id: \.self) { drawnSection($0, stats: stats, play: play, id: id) }
        } else {
            let spanning = shown.filter(\.spansColumns)
            let paired = shown.filter { !$0.spansColumns }
            ForEach(spanning, id: \.self) { drawnSection($0, stats: stats, play: play, id: id) }
            CardRowsLayout(horizontalSpacing: columnSpacing, verticalSpacing: PageStyle.sectionGap) {
                ForEach(paired, id: \.self) { drawnSection($0, stats: stats, play: play, id: id) }
            }
            // Each card fills its row's height, so the two cards of a row line up.
            .environment(\.statsCardFillsRow, true)
        }
    }

    private func drawnSection(
        _ section: StatsSection, stats: PeriodStats, play: PlayStats, id: PeriodStatsID
    ) -> some View {
        self.section(section, stats: stats, play: play, id: id)
            .drawsIn(.section(section), state: drawIn, reduceMotion: reduceMotion)
    }

    @ViewBuilder private func section(
        _ section: StatsSection, stats: PeriodStats, play: PlayStats, id: PeriodStatsID
    ) -> some View {
        let breakdowns = view.stats.breakdowns
        switch section {
        case .highlights:
            HighlightsRow(model: model, view: view, stats: stats, compact: compact)
        case .activity:
            ActivityCard(model: model, activity: stats.activity, statsID: id, today: view.today, compact: compact)
        case .whenYouPlay:
            if let hours = stats.hours, let busiest = stats.busiestTime {
                WhenYouPlayCard(hours: hours, busiest: busiest, statsID: id)
                    // A new period starts with no hour selected.
                    .id(stats.period)
            }
        case .mostPlayed:
            MostPlayedCard(
                model: model, rankings: .of(stats, play: play), view: view)
        case .howYouPlay:
            HowYouPlayCard(play: play, tiles: model.playTiles, compact: compact)
                // A new period opens with no list open.
                .id(stats.period)
        case .catalog:
            CatalogCard(counts: view.stats.counts, open: tapThrough)
        case .keys:
            let rows = BreakdownRow.keys(breakdowns.key)
            BreakdownCard(
                title: StatsCopy.keysHeader, systemImage: "pianokeys",
                headline: rows.first.map { StatsCopy.keysHeadline($0.name) }, rows: rows,
                expanded: $expanded[contains: section], open: tapThrough)
        case .breakdown(let facet):
            BreakdownCard(
                title: facet.label(played: Set(view.input.instruments)), systemImage: "tag", headline: nil,
                rows: BreakdownRow.values(StatsSection.values(of: facet, in: breakdowns), facet: facet),
                expanded: $expanded[contains: section], open: tapThrough)
        case .playedWith:
            PlayedWithCard(players: stats.players)
        case .places:
            PlacesCard(places: stats.places, period: stats.period)
        }
    }

}

extension Set {
    /// Whether the set holds `member`; setting it inserts or removes the member, so a binding
    /// to one member's presence is a key path rather than a closure.
    fileprivate subscript(contains member: Element) -> Bool {
        get { contains(member) }
        set {
            if newValue { insert(member) } else { remove(member) }
        }
    }
}

extension View {
    /// Draws the card in the first time the part of it marked `statsDrawsInWhenShown` enters the
    /// scroll view.
    fileprivate func drawsIn(
        _ card: StatsDrawIn.Card, state: StatsDrawInState, reduceMotion: Bool
    ) -> some View {
        environment(\.statsDrawn, state.value.isDrawn(card, reduceMotion: reduceMotion))
            .environment(\.statsDrawInVisibility, StatsDrawInVisibility(card: card, state: state))
    }
}
