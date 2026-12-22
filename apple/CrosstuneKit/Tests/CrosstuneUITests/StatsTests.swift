import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import GRDB
import SwiftUI
import Synchronization
import Testing

@testable import CrosstuneSync
@testable import CrosstuneUI

#if os(macOS)
    import AppKit
#endif

// Noon UTC keeps every fixture instant on the same local date in any zone a runner uses.
private let opened = Timestamp(iso: "2026-10-04T12:00:00.000Z")!.date
private let utc = TimeZone(identifier: "UTC")!

private final class Counter: Sendable {
    let value = Mutex(0)
}

/// A server whose events pull always fails, as offline or mid-outage, counting each try.
private struct FailingEventsAPI: SyncAPI {
    let eventCalls = Counter()

    func push(_ changes: [Change]) async throws -> [PushResult] { [] }
    func pull(since: Int64) async throws -> PullPage { PullPage(rows: [], nextSince: since, hasMore: false) }
    func events(since: Int64) async throws -> EventsPage {
        eventCalls.value.withLock { $0 += 1 }
        throw URLError(.notConnectedToInternet)
    }
    func refreshBilling() async throws {}
    func account() async throws -> AccountSummary {
        AccountSummary(storage: StorageUsage(usedBytes: 0, quotaBytes: 0, maxFileBytes: 0))
    }
    func searchRecordings(q: String, providers: [String], country: String) async throws -> SearchResponse {
        throw URLError(.badURL)
    }
    func requestUploadSlot(recordingID: String, bytes: Int64, contentType: String) async throws -> UploadSlot {
        throw URLError(.badURL)
    }
    func confirmUpload(recordingID: String, token: String) async throws { throw URLError(.badURL) }
    func downloadURL(recordingID: String) async throws -> DownloadURL { throw URLError(.badURL) }
    func peaksURL(recordingID: String) async throws -> PeaksURL { throw URLError(.badURL) }
    func scanUploadSlot(scanID: String, bytes: Int64) async throws -> SignedURL { throw URLError(.badURL) }
    func scanUploaded(scanID: String) async throws { throw URLError(.badURL) }
    func scanDownload(scanID: String) async throws -> SignedURL { throw URLError(.badURL) }
    func retryRecording(recordingID: String) async throws { throw URLError(.badURL) }
    func putObject(_ url: URL, file: URL, contentType: String) async throws { throw URLError(.badURL) }
    func getObject(_ url: URL, to destination: URL) async throws { throw URLError(.badURL) }
}

private func addTune(
    _ writer: StoreWriter, _ id: String, _ title: String, key: String? = nil, modes: [String] = [],
    genre: String? = nil, composers: [String] = [], timeSignature: String? = nil, learnedFrom: [String] = [],
    created: Timestamp = noon
) throws {
    var tune = Tune(
        id: id, createdAt: created, title: title, genre: genre, key: key, modes: modes, timeSignature: timeSignature)
    tune.setComposerNames(composers)
    try writer.put(tune)
    var userTune = UserTune(id: "u-\(id)", createdAt: created, tuneID: id, status: "known")
    userTune.setLearnedFromNames(learnedFrom)
    try writer.put(userTune)
}

/// The stats from every row of every table, whole, as the stats were once read: what the
/// narrower reads must still produce.
private func statsFromEveryRow(_ db: Database, settingsRow: String, today: String, zone: TimeZone) throws -> Stats {
    let settings = try UserSettings.fetchOne(db, key: settingsRow).flatMap { $0.deletedAt == nil ? $0 : nil }
    let played = Set(settings?.instruments ?? [])
    return computeStats(
        StatsInput(
            today: today, timeZone: zone.identifier, instruments: Vocabulary.instruments.filter(played.contains),
            tunes: try Tune.fetchAll(db).map {
                StatsInput.Tune(
                    id: $0.id, title: $0.title, key: $0.key, modes: $0.modes, tuneType: $0.tuneType, genre: $0.genre,
                    timeSignature: $0.timeSignature, composerNames: $0.composerNames, tunings: .object($0.tunings),
                    deletedAt: $0.deletedAt?.iso)
            },
            userTunes: try UserTune.fetchAll(db).map {
                StatsInput.UserTune(
                    id: $0.id, tuneID: $0.tuneID, status: $0.status, learnedFromNames: $0.learnedFromNames,
                    learnedOn: $0.learnedOn, archivedAt: $0.archivedAt?.iso, createdAt: $0.createdAt.iso,
                    deletedAt: $0.deletedAt?.iso)
            },
            recordings: try Recording.fetchAll(db).map {
                StatsInput.Recording(
                    id: $0.id, tuneID: $0.tuneID, recordedAt: $0.addedAt.iso, durationMs: $0.durationMs.map(Int.init),
                    trimStartMs: Int($0.trimStartMs), trimEndMs: $0.trimEndMs.map(Int.init),
                    deletedAt: $0.deletedAt?.iso)
            },
            recordingLinks: try RecordingLink.fetchAll(db).map {
                StatsInput.Row(id: $0.id, deletedAt: $0.deletedAt?.iso)
            },
            lists: try TuneList.fetchAll(db).map { StatsInput.Row(id: $0.id, deletedAt: $0.deletedAt?.iso) },
            scans: try ScanRecord.fetchAll(db).map {
                StatsInput.Scan(id: $0.id, tuneID: $0.tuneID, deletedAt: $0.deletedAt?.iso)
            },
            scanViews: try ScanView.fetchAll(db).map { StatsInput.ScanView(id: $0.id, startedAt: $0.startedAt.iso) },
            playEvents: try PlayEvent.fetchAll(db).map {
                StatsInput.PlayEvent(id: $0.id, startedAt: $0.startedAt.iso, listenedMs: Int($0.listenedMs))
            },
            practiceSessions: try PracticeSession.fetchAll(db).map {
                StatsInput.PracticeSession(id: $0.id, startedAt: $0.startedAt.iso, durationMs: Int($0.durationMs))
            },
            statusChanges: try StatusChange.fetchAll(db).map {
                StatsInput.StatusChange(id: $0.id, fromStatus: $0.fromStatus, changedAt: $0.changedAt.iso)
            }))
}

/// The instant `count` minutes after `noon`.
private func minutesAfterNoon(_ count: Int64) -> Timestamp {
    Timestamp(milliseconds: noon.milliseconds + count * 60_000)
}

/// A loop of Sally Ann, played long enough to be the Most looped highlight.
private let sallyAnnLoop = PlayStats.LoopRow(
    loopID: "l1", tuneID: "t1", label: "B part", startMs: 0, endMs: 16_000, ms: 600_000)

@MainActor
private func loaded(
    _ store: CrosstuneStore, engine: SyncEngine? = nil, sourceLocation: SourceLocation = #_sourceLocation
) async throws -> StatsModel {
    let model = StatsModel(store: store, engine: engine, now: opened, timeZone: utc)
    try await eventually(sourceLocation: sourceLocation) { model.view != nil && model.periodStats != nil }
    return model
}

@MainActor
private func loadedSummary(_ store: CrosstuneStore, sourceLocation: SourceLocation = #_sourceLocation) async throws
    -> LiveQuery<StatsSummary?>
{
    let summary = StatsSummary.live(store)
    try await eventually(sourceLocation: sourceLocation) { summary.value != nil }
    return summary
}

@MainActor
@Suite struct StatsTests {
    @Test func summaryRowShowsCountsAndTime() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann")
            try addTune(writer, "t2", "Cluck Old Hen")
            try writer.put(TuneList(name: "Jam"))
            // Nine hours and twelve minutes.
            try writer.put(
                Recording(tuneID: "t1", source: "microphone", addedAt: noon, durationMs: 33_120_000))
        }
        let summary = try await loadedSummary(store)
        #expect(summary.value?.line == "2 tunes · 1 list · 1 recording · 9 h 12 min")
        #expect(
            StatsCopy.summaryLine(tunes: 1, lists: 0, recordings: 2, scans: 0, ms: 0)
                == "1 tune · 0 lists · 2 recordings · 0 min")
        #expect(
            StatsCopy.summaryLine(tunes: 1_212, lists: 1, recordings: 1, scans: 0, ms: 60_000).hasPrefix("1,212 tunes"))
    }

    @Test func scansShowInTheSummaryAndCountsOnlyWhenThereAreAny() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann")
            try addTune(writer, "t2", "Cluck Old Hen")
        }
        let summary = try await loadedSummary(store)
        #expect(summary.value?.line == "2 tunes · 0 lists · 0 recordings · 0 min")
        let model = try await loaded(store)
        #expect(model.stats?.counts.scans == 0)

        try await store.write { writer in
            for (id, tuneID) in [("s1", "t1"), ("s2", "t1"), ("s3", "t2")] {
                try writer.put(ScanRecord(id: id, tuneID: tuneID, width: 600, height: 800))
            }
        }
        try await eventually { model.stats?.counts.scans == 3 }
        try await eventually { summary.value?.scans == 3 }
        #expect(summary.value?.line == "2 tunes · 0 lists · 0 recordings · 3 scans · 0 min")
        let counts = try #require(model.stats?.counts)
        #expect(StatsCopy.scansLine(scans: counts.scans, tunes: counts.scanTunes) == "3 scans across 2 tunes")
    }

    @Test func aScanViewOnTheDeviceMarksItsDay() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann")
            try writer.record(ScanView(tuneID: "t1", context: "tune", startedAt: noon, viewedMs: 4_000))
        }
        let model = try await loaded(store)
        let day = try #require(model.periodStats?.activity.days.first { $0.date == "2026-09-25" })
        #expect(day.scanViews == 1)
        #expect(StatsCopy.activityDayDetail(day, today: "2026-10-04").contains("1 scan viewed"))
    }

    @Test func anEmptyCatalogShowsOnlyTheCatalogCard() async throws {
        let root = TemporaryRoot()
        let model = try await loaded(try root.open())
        let view = try #require(model.view)
        #expect(
            StatsSection.shown(
                try #require(model.periodStats), play: try #require(model.playStats), catalog: view.stats) == [.catalog]
        )
    }

    @Test func unusedAttributeHasNoSection() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { try addTune($0, "t1", "Sally Ann", key: "D", modes: ["major"]) }
        let model = try await loaded(store)
        let sections = StatsSection.shown(
            try #require(model.periodStats), play: try #require(model.playStats),
            catalog: try #require(model.view).stats)
        #expect(sections == [.catalog, .keys])
    }

    @Test func valueRowsCarryTheirFacets() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write {
            try addTune($0, "t1", "Sally Ann", composers: ["Ed Haley"], timeSignature: "3/4", learnedFrom: ["Kevin"])
        }
        let model = try await loaded(store)
        let sections = StatsSection.shown(
            try #require(model.periodStats), play: try #require(model.playStats),
            catalog: try #require(model.view).stats)
        let facets = sections.compactMap { section -> CatalogFacet? in
            if case .breakdown(let facet) = section { facet } else { nil }
        }
        #expect(facets == [.timeSignature, .composer, .learnedFrom])
        #expect(StatsLink.value("Ed Haley", facet: .composer) == [.composer: "Ed Haley"])
    }

    @Test func statsRenderOfflineFromLocalRows() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { try addTune($0, "t1", "Sally Ann") }
        let api = FailingEventsAPI()
        let engine = SyncEngine(
            store: store, api: api, uploads: UploadsDisabled(), isOffline: { false }, sleep: { _ in })
        let model = try await loaded(store, engine: engine)
        await model.appeared()?.value
        #expect(model.appeared() == nil)
        await engine.stopAndWait()
        #expect(api.eventCalls.value.withLock { $0 } == 1)
        #expect(model.view?.stats.counts.tunes == 1)
    }

    @Test func keyValueSetsCatalogFilter() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann", key: "D", modes: ["major"], genre: "Irish")
            try addTune(writer, "t2", "Kesh", key: "E", modes: ["dorian"])
            try writer.setMeta(
                .catalogFilters,
                to: CatalogFilters(status: "known", facets: [.genre: "Irish"], archived: true, missing: .audio).stored)
        }
        let catalog = CatalogModel(store: store)
        try await eventually { catalog.results?.filters.facets[.genre] == "Irish" }
        catalog.query = "reel"
        let place = ShellPlace()
        place.tab = .settings
        place.tabPaths[.catalog] = PagePath(tune: "t2")
        let open = CatalogTapThrough(catalog: catalog, showRoot: MenuAction { place.showTabRoot(.catalog) })

        open(try #require(StatsLink.key("D")))
        #expect(catalog.query.isEmpty)
        #expect(place.tab == .catalog)
        #expect(place.tabPaths[.catalog]?.tune == nil)
        try await eventually { !catalog.isSavingFilters }
        var stored = CatalogFilters(stored: try await store.meta(.catalogFilters, as: JSONValue.self))
        #expect(stored == CatalogFilters(facets: [.key: "D"]))

        open(try #require(StatsLink.keyMode(key: "E", mode: "dorian")))
        try await eventually { !catalog.isSavingFilters }
        stored = CatalogFilters(stored: try await store.meta(.catalogFilters, as: JSONValue.self))
        #expect(stored == CatalogFilters(facets: [.key: "E", .mode: "dorian"]))

        open(status: "learning")
        try await eventually { !catalog.isSavingFilters }
        stored = CatalogFilters(stored: try await store.meta(.catalogFilters, as: JSONValue.self))
        #expect(stored == CatalogFilters(status: "learning"))
    }

    @Test func splitViewOpensTheCatalogRow() {
        let place = ShellPlace()
        place.sidebar = .recordings
        place.showSidebarRoot(.catalog)
        #expect(place.sidebar == .catalog)
    }

    @Test func showAllRevealsEveryRowAndShowLessCollapses() {
        let twelve = Array(0..<12)

        let collapsed = StatsBreakdown.visible(twelve, expanded: false)
        #expect(collapsed.shown == Array(0..<6))
        #expect(collapsed.expands)

        let opened = StatsBreakdown.visible(twelve, expanded: true)
        #expect(opened.shown == twelve)
        #expect(opened.expands)

        let six = StatsBreakdown.visible(Array(0..<6), expanded: false)
        #expect(six.shown == Array(0..<6))
        #expect(six.expands == false)
    }

    @Test(arguments: [(CGFloat(0), 1), (488, 1), (655, 1), (656, 2), (1_000, 2)])
    func cardsSitInTwoColumnsOnlyWhereBothFit(width: CGFloat, columns: Int) {
        #expect(StatsDocument.columnCount(width: width, minimumColumnWidth: 320, spacing: 16) == columns)
    }

    @Test(arguments: [(CGFloat(1_009), 3), (1_010, 6), (1_400, 6)])
    func cardsShareOneRowOnlyWhereEveryCardFits(width: CGFloat, columns: Int) {
        let sixCards = Array(repeating: CGFloat(160), count: 6)
        #expect(
            CardRowsLayout.columnCount(width: width, oneRowCardWidths: sixCards, spacing: 10, columns: 3) == columns)
    }

    @Test(arguments: [
        // A year's months: all when they fit, else every second or third from January.
        (12, 12, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]),
        (12, 8, [0, 2, 4, 6, 8, 10]),
        (12, 4, [0, 3, 6, 9]),
        // A long All time never shows more than 12, however wide the chart.
        (30, 40, [0, 3, 6, 9, 12, 15, 18, 21, 24, 27]),
    ])
    func overTimeLabelsOnlyTheBarsThatFit(bars: Int, fitting: Int, labeled: [Int]) {
        let labels = (0..<bars).map(String.init)
        #expect(OverTimeChart.axisLabels(labels, fitting: fitting) == labeled.map(String.init))
    }

    @Test func shareBarIsCountOverMaxWithinZeroToOne() {
        #expect(RankedRow<EmptyView>.share(count: 5, max: 10) == 0.5)
        #expect(RankedRow<EmptyView>.share(count: 12, max: 10) == 1)
        #expect(RankedRow<EmptyView>.share(count: -1, max: 10) == 0)
        #expect(RankedRow<EmptyView>.share(count: 3, max: 0) == 0)
    }

    @Test func catalogLineListsOnlyNonzeroCounts() {
        func counts(lists: Int, links: Int, scans: Int, archived: Int) -> Stats.Counts {
            Stats.Counts(
                known: 0, learning: 0, wantToLearn: 0, tunes: 0, archived: archived, lists: lists, recordings: 6,
                links: links, scans: scans, scanTunes: 1, recordedMs: 0)
        }
        #expect(StatsCopy.catalogCountsLine(counts(lists: 0, links: 0, scans: 0, archived: 0)) == nil)
        #expect(StatsCopy.catalogCountsLine(counts(lists: 2, links: 0, scans: 0, archived: 0)) == "Lists 2")
        #expect(
            StatsCopy.catalogCountsLine(counts(lists: 2, links: 3, scans: 4, archived: 1))
                == "Lists 2 · Links 3 · \(StatsCopy.scansLine(scans: 4, tunes: 1)) · \(StatsCopy.archivedLine(1))")
    }

    @Test func aKeyRowCountsEveryTuneInTheKey() {
        let rows = KeyRanking.rows([
            Stats.KeyRow(
                key: "D", count: 5, modes: [.init(value: "major", count: 3), .init(value: "dorian", count: 1)])
        ])
        #expect(rows.first { $0.mode == nil }?.count == 5)
    }

    @Test func aModeRowCountsItsTunesWhichAlsoCountInTheKey() {
        let rows = KeyRanking.rows([
            Stats.KeyRow(key: "D", count: 3, modes: [.init(value: "major", count: 3)]),
            Stats.KeyRow(key: "A", count: 2, modes: [.init(value: "dorian", count: 2)]),
        ])
        #expect(rows.map(\.name) == ["D", "D major", "A", "A dorian"])
        #expect(rows.map(\.count) == [3, 3, 2, 2])
    }

    @Test func modeOtherGetsNoRow() {
        let rows = KeyRanking.rows([Stats.KeyRow(key: "G", count: 2, modes: [.init(value: "other", count: 2)])])
        #expect(rows.map(\.name) == ["G"])
        #expect(rows.map(\.count) == [2])
    }

    @Test func playedWithAndPlacesAreAbsentWhenEmpty() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann")
            try writer.put(Recording(id: "r1", tuneID: "t1", source: "microphone", addedAt: noon, durationMs: 60_000))
        }
        let model = try await loaded(store)
        var sections = StatsSection.shown(
            try #require(model.periodStats), play: try #require(model.playStats),
            catalog: try #require(model.view).stats)
        #expect(sections.contains(.playedWith) == false)
        #expect(sections.contains(.places) == false)

        try await store.write { writer in
            try writer.put(
                Recording(
                    id: "r2", tuneID: "t1", source: "microphone", addedAt: noon, durationMs: 60_000,
                    playerNames: ["Ruth Adams"], placeLat: 45.5, placeLon: -122.6))
        }
        try await eventually { model.periodStats?.places.isEmpty == false }
        sections = StatsSection.shown(
            try #require(model.periodStats), play: try #require(model.playStats),
            catalog: try #require(model.view).stats)
        #expect(sections.contains(.playedWith))
        #expect(sections.contains(.places))
    }

    @Test func activityDayDetailNamesOnlyNonzeroParts() {
        let day = PeriodStats.ActivityDay(
            date: "2026-03-14", playingMs: 2_520_000, recordings: 1, tunesAdded: 2, statusChanges: 0, scanViews: 0,
            weightMs: 1, level: 2)
        #expect(
            StatsCopy.activityDayDetail(day, today: "2026-10-04")
                == "Sat, Mar 14 · 42 min playing recordings · 1 recording made · 2 tunes added")
        let single = PeriodStats.ActivityDay(
            date: "2025-03-14", playingMs: 0, recordings: 0, tunesAdded: 0, statusChanges: 1, scanViews: 1,
            weightMs: 0, level: 1)
        #expect(
            StatsCopy.activityDayDetail(single, today: "2026-10-04")
                == "Fri, Mar 14, 2025 · 1 scan viewed · 1 status change")
    }

    // Literal on purpose: these pin the words to web/src/features/stats/copy.ts.
    @Test func scanLinesReadAsTheWebsDo() {
        #expect(StatsCopy.scansLine(scans: 86, tunes: 41) == "86 scans across 41 tunes")
        #expect(StatsCopy.scansLine(scans: 1, tunes: 1) == "1 scan across 1 tune")
        #expect(
            StatsCopy.summaryLine(tunes: 212, lists: 14, recordings: 37, scans: 86, ms: 33_120_000)
                == "212 tunes · 14 lists · 37 recordings · 86 scans · 9 h 12 min")
        #expect(
            StatsCopy.summaryLine(tunes: 1, lists: 1, recordings: 1, scans: 1, ms: 0)
                == "1 tune · 1 list · 1 recording · 1 scan · 0 min")
    }

    @Test func linesReadAsTheWebsDo() {
        #expect(
            StatsCopy.onThisDayLine(.init(kind: .tuneAdded, id: "t", years: 1), title: "Sally Ann")
                == "One year ago you added Sally Ann")
        #expect(
            StatsCopy.onThisDayLine(.init(kind: .learned, id: "t", years: 2), title: nil)
                == "You learned a tune 2 years ago")
        #expect(
            StatsCopy.onThisDayLine(.init(kind: .recording, id: "r", years: 1), title: "Cluck Old Hen")
                == "One year ago you added a recording of Cluck Old Hen")
        #expect(
            StatsCopy.onThisDayLine(.init(kind: .recording, id: "r", years: 3), title: "Cluck Old Hen")
                == "3 years ago you added a recording of Cluck Old Hen")
        #expect(
            StatsCopy.onThisDayLine(.init(kind: .recording, id: "r", years: 1), title: nil)
                == "One year ago you added a recording")
        #expect(
            StatsCopy.onThisDayLine(.init(kind: .firstTune, id: "t", years: 1), title: "Kesh")
                == "Your first tune, Kesh, one year ago")
        #expect(
            StatsCopy.rarityLine(.init(attribute: .keyMode, value: "E dorian", tuneID: "t"), played: [])
                == "Your only tune in E dorian")
        #expect(
            StatsCopy.rarityLine(
                .init(attribute: .tuning, value: "AEAE", instrument: "violin", tuneID: "t"), played: [])
                == "Your only violin tune in AEAE")
        #expect(
            StatsCopy.rarityLine(
                .init(attribute: .tuning, value: "Sawmill (gDGCD)", instrument: "five_string_banjo", tuneID: "t"),
                played: ["five_string_banjo"])
                == "Your only banjo tune in Sawmill (gDGCD)")
        #expect(
            StatsCopy.rarityLine(.init(attribute: .tuneType, value: "reel", tuneID: "t"), played: [])
                == "Your only reel")
        #expect(StatsCopy.archivedLine(1) == "1 archived tune, not counted above")
    }

    @Test func labelsTheWeekHoldingEachFirst() {
        // 2026-08-30 is a Sunday, so September's 1st falls in the first week.
        let calendar = ActivityCalendar(
            .init(visible: true, start: "2026-08-01", end: "2026-10-04", activeDays: 0, days: []))
        let labels = StatsCopy.weekMonthLabels(calendar)
        #expect(labels.prefix(10) == ["Aug", nil, nil, nil, nil, "Sep", nil, nil, nil, "Oct"])
    }

    // Literal on purpose: these pin the words to web/src/features/stats/copy.ts.
    @Test func periodCardWordsReadAsTheWebsDo() {
        #expect(StatsCopy.hourLabel(0) == "12 am")
        #expect(StatsCopy.hourLabel(12) == "12 pm")
        #expect(StatsCopy.hourLabel(15) == "3 pm")
        #expect(StatsCopy.hourCellDetail(weekday: 6, hour: 15, ms: 9_600_000) == "Sundays, 3 pm · 2 h 40 m")
        #expect(StatsCopy.busiestTimeHeadline(.init(weekday: 6, part: .afternoon)) == "Sunday afternoons")
        #expect(StatsCopy.daysWithMusic(1) == "1 day with music")
        #expect((0..<7).map(StatsCopy.weekdayShortName) == ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"])
        #expect(StatsCopy.dayLabel("2026-03-14", today: "2026-10-04") == "Mar 14")
        #expect(StatsCopy.dayLabel("2025-03-14", today: "2026-10-04") == "Mar 14, 2025")
        #expect(StatsCopy.recordedTotal(33_120_000) == "9 h 12 m recorded")
        #expect(StatsCopy.addedMonthLine("2025-03-14") == "Added Mar 2025")
        #expect(
            StatsCopy.busiestDayDetail(playingMs: 11_520_000, recordings: 1, tunesAdded: 0)
                == "3 h 12 m playing recordings")
        #expect(
            StatsCopy.busiestDayDetail(playingMs: 0, recordings: 1, tunesAdded: 2) == "1 recording made · 2 tunes added"
        )
        #expect(StatsCopy.busiestDayDetail(playingMs: 0, recordings: 0, tunesAdded: 0) == nil)
    }

    // Grouped rows and pages on iOS and macOS, with a margin past each.
    private static let lightSurfaces: [UInt32] = [0xffffff, 0xf5f5f5, 0xf2f2f7, 0xececec, 0xe5e5ea]
    private static let darkSurfaces: [UInt32] = [0x000000, 0x1c1c1e, 0x1e1e1e, 0x2c2c2e, 0x323232, 0x3a3a3c]

    private static func packed(_ hex: String) -> UInt32 { UInt32(hex.dropFirst(), radix: 16)! }

    private static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ rgb: UInt32) -> Double {
            func channel(_ shift: UInt32) -> Double {
                let c = Double(rgb >> shift & 0xff) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test func everyHeatStepContrastsWithEverySurface() {
        for step in Primitive.heatmapLight {
            for surface in Self.lightSurfaces { #expect(Self.contrast(step, surface) >= 3) }
        }
        for step in Primitive.heatmapDark {
            for surface in Self.darkSurfaces { #expect(Self.contrast(step, surface) >= 3) }
        }
    }

    @Test func heatmapStepsMatchTheWeb() {
        let web: [(light: String, dark: String)] = [
            ("#7a78dc", "#7f7de0"), ("#5856d6", "#9593f0"), ("#3f3db0", "#adabf7"), ("#2a2980", "#cfcefb"),
        ]
        for (index, expected) in web.enumerated() {
            #expect(Palette.heatmapHex(index + 1, dark: false) == expected.light)
            #expect(Palette.heatmapHex(index + 1, dark: true) == expected.dark)
        }
    }

    @Test func statsColorsMatchTheWebAndContrastWithEverySurface() {
        let web: [Palette.StatsColor: (light: String, dark: String)] = [
            .tunesAdded: ("#c95a29", "#f08a5d"), .tunesLearned: ("#248a3d", "#30d158"),
            .recordings: ("#c43d6e", "#f07aa0"), .timePlaying: ("#5856d6", "#a09ef7"),
            .people: ("#0e7c86", "#4cc9d3"), .places: ("#8e44ad", "#c995e6"),
        ]
        #expect(Set(Palette.StatsColor.allCases) == Set(web.keys))
        let surfaces = (
            light: Self.lightSurfaces + [Self.packed(Palette.hex(.surface, .light))],
            dark: Self.darkSurfaces + [Self.packed(Palette.hex(.surface, .dark))]
        )
        for (color, expected) in web {
            #expect(Palette.statsHex(color, dark: false) == expected.light)
            #expect(Palette.statsHex(color, dark: true) == expected.dark)
            for surface in surfaces.light {
                #expect(Self.contrast(Self.packed(expected.light), surface) >= 3)
            }
            for surface in surfaces.dark {
                #expect(Self.contrast(Self.packed(expected.dark), surface) >= 3)
            }
        }
    }

    #if os(macOS)
        /// The Mac draws the same tested ramp as iOS, not a tint at reduced opacity, whose
        /// lightest step would vanish into the row.
        @Test(arguments: 1...4, [(scheme: ColorScheme.light, dark: false), (scheme: .dark, dark: true)])
        func theMacFillsDaysFromTheRamp(level: Int, appearance: (scheme: ColorScheme, dark: Bool)) {
            let color = NSColor(Palette.heatmap(level, scheme: appearance.scheme)).usingColorSpace(.sRGB)
            let rgb = color.map { color in
                [color.redComponent, color.greenComponent, color.blueComponent]
                    .map { UInt32(($0 * 255).rounded()) }
                    .reduce(0) { $0 << 8 | $1 }
            }
            #expect(rgb.map { String(format: "#%06x", $0) } == Palette.heatmapHex(level, dark: appearance.dark))
            #expect(color?.alphaComponent == 1)
        }
    #endif

    @Test func summaryCountsWhatTheStatsCount() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            for (id, status) in [("t1", "known"), ("t2", "learning"), ("t3", "want_to_learn"), ("t4", "someday")] {
                try writer.put(Tune(id: id, createdAt: noon, title: id))
                try writer.put(UserTune(id: "u-\(id)", createdAt: noon, tuneID: id, status: status))
            }
            try writer.put(Tune(id: "archived", createdAt: noon, title: "Archived"))
            try writer.put(
                UserTune(id: "u-archived", createdAt: noon, tuneID: "archived", status: "known", archivedAt: noon))
            try writer.put(Tune(id: "dropped", createdAt: noon, title: "Dropped"))
            try writer.put(
                UserTune(id: "u-dropped", createdAt: noon, deletedAt: noon, tuneID: "dropped", status: "known"))
            try writer.put(Tune(id: "gone", createdAt: noon, deletedAt: noon, title: "Gone"))
            try writer.put(UserTune(id: "u-gone", createdAt: noon, tuneID: "gone", status: "learning"))
            try writer.put(TuneList(name: "Jam"))
            try writer.put(TuneList(deletedAt: noon, name: "Old"))
            try writer.put(
                Recording(tuneID: "t1", source: "microphone", addedAt: noon, durationMs: 60_000, trimStartMs: 5_000))
            try writer.put(
                Recording(tuneID: "t2", source: "microphone", addedAt: noon, durationMs: 90_000, trimEndMs: 30_000))
            try writer.put(
                Recording(tuneID: nil, source: "microphone", addedAt: noon, trimStartMs: 40_000, trimEndMs: 30_000))
            try writer.put(Recording(tuneID: "t3", source: "microphone", addedAt: noon))
            try writer.put(
                Recording(deletedAt: noon, tuneID: "t1", source: "microphone", addedAt: noon, durationMs: 120_000))
            // Not made in Crosstune, so no stat counts them.
            try writer.put(Recording(tuneID: "t1", source: "upload", addedAt: noon, durationMs: 600_000))
            try writer.put(
                Recording(
                    tuneID: "t2", source: "import", origin: "slippery_hill",
                    originURL: "https://www.slippery-hill.com/x",
                    addedAt: noon, durationMs: 600_000))
            for (index, tuneID) in ["t1", "t1", "t2", "archived", "dropped", "gone"].enumerated() {
                try writer.put(ScanRecord(id: "s\(index)", tuneID: tuneID, width: 600, height: 800))
            }
            try writer.put(ScanRecord(id: "s-deleted", deletedAt: noon, tuneID: "t3", width: 600, height: 800))
        }
        let stats = try #require(try await loaded(store).stats)
        let summary = try #require(try await loadedSummary(store).value ?? nil)
        #expect(
            summary
                == StatsSummary(
                    tunes: stats.counts.tunes, lists: stats.counts.lists, recordings: stats.counts.recordings,
                    scans: stats.counts.scans, recordedMs: stats.counts.recordedMs,
                    byStatus: StatusBar.byStatus(stats.counts)))
        #expect(summary.recordedMs == 85_000)
        #expect(summary.recordings == 4)
        #expect(summary.tunes == 4)
        #expect(summary.scans == 3)
    }

    @Test(arguments: ["UTC", "Pacific/Kiritimati", "Pacific/Pago_Pago", "America/New_York", "Australia/Lord_Howe"])
    func narrowReadsMatchEveryRow(_ zoneID: String) async throws {
        let zone = try #require(TimeZone(identifier: zoneID))
        let today = "2026-10-04"
        let root = TemporaryRoot()
        let store = try root.open()
        // Instants on and around today and its date a year earlier, where a zone moves a row onto
        // or off an anniversary, plus rows long before and after today.
        let instants = [
            "2024-01-01T12:00:00.000Z", "2025-10-03T23:30:00.000Z", "2025-10-04T10:00:00.000Z",
            "2025-10-04T13:30:00.000Z", "2025-10-05T00:30:00.000Z", "2025-10-05T11:00:00.000Z",
            "2026-03-08T07:30:00.000Z", "2026-10-04T00:15:00.000Z", "2026-10-04T23:45:00.000Z",
            "2026-10-05T09:00:00.000Z", "2026-10-06T12:00:00.000Z", "2027-01-01T00:00:00.000Z",
        ].map { Timestamp(iso: $0)! }
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann", key: "D", modes: ["major"], genre: "Old-time", created: instants[1])
            try addTune(writer, "t2", "Kesh", key: "G", modes: ["major"], genre: "Irish", created: instants[4])
            try addTune(writer, "t3", "Cluck Old Hen", created: instants[8])
            for (index, at) in instants.enumerated() {
                try writer.put(
                    Recording(
                        id: "r\(index)", tuneID: index.isMultiple(of: 2) ? "t1" : nil, source: "microphone",
                        addedAt: at, label: "Recording \(index)", durationMs: Int64(60_000 * (index + 1)),
                        trimStartMs: 1_000))
                try writer.record(
                    PlayEvent(context: "tune", startedAt: at, listenedMs: Int64(30_000 * (index + 1)), tuneID: "t1"))
                try writer.record(
                    PracticeSession(
                        recordingID: "r\(index)", startedAt: at, durationMs: Int64(90_000 * (index + 1)),
                        speedPercent: 100, pitchCents: 0))
                try writer.record(ScanView(tuneID: "t2", context: "tune", startedAt: at, viewedMs: 4_000))
            }
        }
        try await store.database.write { db in
            for (index, at) in instants.enumerated() {
                try StatusChange(
                    id: "c\(index)", serverSeq: Int64(index + 1), userTuneID: "u-t1",
                    fromStatus: index.isMultiple(of: 3) ? nil : "learning", toStatus: "known", changedAt: at
                ).insert(db)
            }
        }
        let settingsRow = settingsID(clerkUserID: store.userID)
        let (narrow, whole) = try await store.database.read { db in
            (
                try StatsView.fetch(db, settingsRow: settingsRow, today: today, timeZone: zone).stats,
                try statsFromEveryRow(db, settingsRow: settingsRow, today: today, zone: zone)
            )
        }
        #expect(narrow == whole)
    }

    @Test func aValueTheCatalogWouldReadAsAnyOrNoKeyOnlyReads() {
        #expect(StatsLink.value("Irish", facet: .genre) == [.genre: "Irish"])
        #expect(StatsLink.value("All", facet: .genre) == nil)
        #expect(StatsLink.value("None", facet: .genre) == [.genre: "None"])
        // Time signature and learned from only read on the stats page.
        #expect(StatsLink.value("3/4", facet: .timeSignature) == nil)
        #expect(StatsLink.value("Kevin", facet: .learnedFrom) == nil)
        #expect(StatsLink.key("None") == nil)
        #expect(StatsLink.keyMode(key: "D", mode: "ALL") == nil)
        #expect(StatsLink.keyMode(key: "D", mode: "major") == [.key: "D", .mode: "major"])
    }

    @Test func aRecordingOpenedFromStatsReportsTheStatsSource() throws {
        let place = ShellPlace()
        let player = PlayerModel(audio: FakeAudio())
        let opener = RecordingPageOpener.shell(place, player: player)

        let open = try #require(StatsTarget.recording("r1").recordingOpen(with: opener))
        open()

        #expect(place.takeUnreportedOpen(of: "r1")?.source == .stats)
        #expect(player.pageSource == .stats)
        // A tune opens another way, and outside the shell, as in the Mac Settings window, nothing opens.
        #expect(StatsTarget.tune("t1").recordingOpen(with: opener) == nil)
        #expect(StatsTarget.recording("r1").recordingOpen(with: nil) == nil)
    }

    @Test func aCatalogTapLandsBeforeTheCatalogLoads() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { try addTune($0, "t1", "Sally Ann", key: "D", modes: ["major"]) }
        let catalog = CatalogModel(store: store)
        let place = ShellPlace()
        CatalogTapThrough(catalog: catalog, showRoot: MenuAction { place.showTabRoot(.catalog) })(
            try #require(StatsLink.key("D")))
        try await eventually {
            let stored = try await store.meta(.catalogFilters, as: JSONValue.self)
            return CatalogFilters(stored: stored) == CatalogFilters(facets: [.key: "D"])
        }
        try await eventually { catalog.results?.filters == CatalogFilters(facets: [.key: "D"]) }
    }

    @Test func opensOnTheCurrentYear() async throws {
        let root = TemporaryRoot()
        let model = try await loaded(try root.open())
        #expect(model.period == .year(2026))
        #expect(model.periodStats?.period == .year(2026))
    }

    @Test func stepsThroughTheYearsWithDataAndStopsAtTheEnds() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann", created: Timestamp(iso: "2025-03-14T12:00:00.000Z")!)
        }
        let model = try await loaded(store)
        try await eventually { model.overview?.years == [2025, 2026] }
        model.stepYear(1)
        #expect(model.period == .year(2026))
        model.stepYear(-1)
        #expect(model.period == .year(2025))
        try await eventually { model.periodStats?.period == .year(2025) }
        #expect(model.periodStats?.totals.tunesAdded == 1)
        model.stepYear(-1)
        #expect(model.period == .year(2025))
        #expect(!model.canStepYear(-1))
        #expect(model.canStepYear(1))
    }

    @Test func stepsOnFromAShownYearThatLostItsData() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann", created: Timestamp(iso: "2024-03-14T12:00:00.000Z")!)
            try addTune(writer, "t2", "Cluck Old Hen", created: Timestamp(iso: "2025-03-14T12:00:00.000Z")!)
        }
        let model = try await loaded(store)
        try await eventually { model.overview?.years == [2024, 2025, 2026] }
        model.stepYear(-1)
        #expect(model.period == .year(2025))
        let created = Timestamp(iso: "2025-03-14T12:00:00.000Z")!
        try await store.write { writer in
            try writer.put(
                UserTune(id: "u-t2", createdAt: created, deletedAt: noon, tuneID: "t2", status: "known"))
        }
        try await eventually { model.overview?.years == [2024, 2026] }
        #expect(model.canStepYear(-1))
        #expect(model.canStepYear(1))
        model.stepYear(-1)
        #expect(model.period == .year(2024))
    }

    @Test(arguments: [
        (recorded: [Int?.none, 60_000, 120_000], average: Double?.some(90_000)),
        (recorded: [Int?.none, .none], average: Double?.none),
    ])
    func overTimeAverageLeavesOutPointsBeforeTracking(recorded: [Int?], average: Double?) {
        let points = recorded.enumerated().map { index, value in
            OverTimePoint(label: "2026-0\(index + 1)", recorded: value, previousLabel: nil, previous: nil)
        }
        #expect(OverTimePoint.average(points) == average)
    }

    @Test func leavingAllTimeReturnsToTheYearShownBefore() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann", created: Timestamp(iso: "2025-03-14T12:00:00.000Z")!)
        }
        let model = try await loaded(store)
        try await eventually { model.overview?.years == [2025, 2026] }
        model.stepYear(-1)
        model.toggleAllTime()
        #expect(model.period == .allTime)
        try await eventually { model.periodStats?.period == .allTime }
        model.stepYear(1)
        #expect(model.period == .allTime)
        model.toggleAllTime()
        #expect(model.period == .year(2025))
    }

    @Test func busiestDayInAllTimeOpensItsYearWithTheDaySelected() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann", created: Timestamp(iso: "2025-03-14T12:00:00.000Z")!)
        }
        let model = try await loaded(store)
        try await eventually { model.overview?.years == [2025, 2026] }
        model.toggleAllTime()
        model.selectBusiestDay("2025-03-14")
        #expect(model.period == .year(2025))
        #expect(model.selectedDate == "2025-03-14")
        model.selectBusiestDay("2025-03-20")
        #expect(model.period == .year(2025))
        #expect(model.selectedDate == "2025-03-20")
    }

    @Test(arguments: [
        (learnedOn: String?.none, measures: [StatsMeasure.tunesAdded, .recordings, .timePlaying]),
        (learnedOn: "2026-03-01", measures: [StatsMeasure.tunesAdded, .tunesLearned, .recordings, .timePlaying]),
    ])
    func measuresLeaveOutTunesLearnedWithoutLearning(learnedOn: String?, measures: [StatsMeasure]) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try writer.put(Tune(id: "t1", createdAt: noon, title: "Sally Ann"))
            try writer.put(
                UserTune(id: "u-t1", createdAt: noon, tuneID: "t1", status: "known", learnedOn: learnedOn))
        }
        let model = try await loaded(store)
        #expect(model.measures == measures)
        model.select(measure: .tunesLearned)
        #expect(model.measure == (measures.contains(.tunesLearned) ? .tunesLearned : .tunesAdded))
    }

    @Test func periodStatsReadPlayersPlacesAndTimePlayingFromTheStore() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann")
            try writer.put(SavedPlace(id: "p1", name: "The Hall", lat: 45.5, lon: -122.6))
            try writer.put(
                Recording(
                    id: "r1", tuneID: "t1", source: "microphone", addedAt: noon, durationMs: 60_000,
                    playerNames: ["Ruth Adams", "Ben Lee"], placeLat: 45.5, placeLon: -122.6, placeID: "p1"))
            try writer.record(
                PlayEvent(context: "tune", startedAt: noon, listenedMs: 120_000, recordingID: "r1", tuneID: "t1"))
            // A link's play counts nowhere.
            try writer.record(
                PlayEvent(context: "tune", startedAt: noon, listenedMs: 600_000, linkID: "l1", tuneID: "t1"))
            try writer.record(
                PracticeSession(
                    recordingID: "r1", tuneID: "t1", startedAt: noon, durationMs: 180_000, speedPercent: 100,
                    pitchCents: 0))
        }
        let stats = try #require(try await loaded(store).periodStats)
        #expect(stats.totals.timePlayingMs == 300_000)
        #expect(stats.mostPlayed.map(\.tuneID) == ["t1"])
        #expect(stats.players.map(\.name) == ["Ben Lee", "Ruth Adams"])
        #expect(stats.places.map(\.name) == ["The Hall"])
    }

    @Test func aComputedPeriodFollowsAWriteAfterItWasComputed() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = try await loaded(store)
        model.toggleAllTime()
        try await eventually { model.periodStats?.period == .allTime }
        #expect(model.periodStats?.totals.recordings == 0)
        try await store.write { writer in
            try writer.put(Recording(tuneID: nil, source: "microphone", addedAt: noon, durationMs: 60_000))
        }
        try await eventually { model.periodStats?.totals.recordings == 1 }
        #expect(model.periodStats?.period == .allTime)
    }

    @Test func tunesLearnedFallsBackToTunesAddedWhenLearningStops() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try writer.put(Tune(id: "t1", createdAt: noon, title: "Sally Ann"))
            try writer.put(
                UserTune(id: "u-t1", createdAt: noon, tuneID: "t1", status: "known", learnedOn: "2026-03-01"))
        }
        let model = try await loaded(store)
        model.select(measure: .tunesLearned)
        #expect(model.measure == .tunesLearned)
        try await store.write { writer in
            try writer.put(UserTune(id: "u-t1", createdAt: noon, tuneID: "t1", status: "known"))
        }
        try await eventually { model.overview?.usesLearning == false }
        #expect(model.measure == .tunesAdded)
        #expect(model.measures.contains(model.measure))
    }

    @Test func mostPlayedOpensOnPlaysAndSwitchesToTime() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann")
            try addTune(writer, "t2", "Cluck Old Hen")
            try writer.put(Recording(id: "r1", tuneID: "t1", source: "microphone", addedAt: noon, durationMs: 60_000))
            try writer.put(Recording(id: "r2", tuneID: "t2", source: "microphone", addedAt: noon, durationMs: 60_000))
            for _ in 0..<48 {
                try writer.record(
                    PlayEvent(context: "tune", startedAt: noon, listenedMs: 1_000, recordingID: "r1", tuneID: "t1"))
            }
            try writer.record(
                PlayEvent(context: "tune", startedAt: noon, listenedMs: 600_000, recordingID: "r2", tuneID: "t2"))
        }
        let model = try await loaded(store)
        func shownRows() throws -> (offersSwitch: Bool, tuneIDs: [String], values: [String]) {
            let rankings = MostPlayedRankings.of(
                try #require(model.periodStats), play: try #require(model.playStats))
            let rows = rankings.rows(rankings.shown(model.mostPlayedMeasure))
            return (rankings.offersSwitch, rows.map(\.tuneID), rows.map(\.value))
        }
        let opened = try shownRows()
        #expect(opened.offersSwitch)
        #expect(opened.tuneIDs == ["t1", "t2"])
        #expect(opened.values == [StatsCopy.countPlays(48), StatsCopy.countPlays(1)])

        model.select(mostPlayed: .time)
        let switched = try shownRows()
        #expect(switched.tuneIDs == ["t2", "t1"])
        #expect(switched.values == [StatsCopy.formatTimePlaying(600_000), StatsCopy.formatTimePlaying(48_000)])
    }

    @Test(arguments: [
        (plays: true, time: false, shown: MostPlayedMeasure.plays),
        (plays: false, time: true, shown: MostPlayedMeasure.time),
    ])
    func mostPlayedShowsTheOnlyRankingWithRowsAndNoSwitch(plays: Bool, time: Bool, shown: MostPlayedMeasure) {
        let rankings = MostPlayedRankings(
            byPlays: plays ? [PlayStats.TunePlays(tuneID: "t1", plays: 3)] : [],
            byTime: time ? [PeriodStats.TunePlayingTime(tuneID: "t1", ms: 60_000)] : [])
        #expect(!rankings.offersSwitch)
        for chosen in MostPlayedMeasure.allCases {
            #expect(rankings.shown(chosen) == shown)
        }
        #expect(rankings.rows(shown).map(\.tuneID) == ["t1"])
    }

    @Test func mostPlayedShowsForAPeriodWithOnlyLinkPlays() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann")
            try writer.record(
                PlayEvent(context: "tune", startedAt: noon, listenedMs: 60_000, linkID: "l1", tuneID: "t1"))
        }
        let model = try await loaded(store)
        #expect(model.periodStats?.mostPlayed.isEmpty == true)
        let sections = StatsSection.shown(
            try #require(model.periodStats), play: try #require(model.playStats),
            catalog: try #require(model.view).stats)
        #expect(sections.contains(.mostPlayed))
    }

    @Test func mostPlayedReturnsToPlaysWhenThePeriodChanges() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann", created: Timestamp(iso: "2025-03-14T12:00:00.000Z")!)
        }
        let model = try await loaded(store)
        try await eventually { model.overview?.years == [2025, 2026] }
        model.select(mostPlayed: .time)
        model.stepYear(-1)
        #expect(model.mostPlayedMeasure == .time)
        try await eventually { model.periodStats?.period == .year(2025) }
        #expect(model.mostPlayedMeasure == .plays)
        model.select(mostPlayed: .time)
        model.toggleAllTime()
        try await eventually { model.periodStats?.period == .allTime }
        #expect(model.mostPlayedMeasure == .plays)
        model.select(mostPlayed: .time)
        model.selectBusiestDay("2025-03-14")
        try await eventually { model.periodStats?.period == .year(2025) }
        #expect(model.mostPlayedMeasure == .plays)
        model.select(mostPlayed: .time)
        model.selectBusiestDay("2025-03-20")
        #expect(model.mostPlayedMeasure == .time)
    }

    /// The stats of a catalog that holds Sally Ann in D, for the play cards that name a tune.
    private func sallyAnnView() async throws -> StatsView {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in try addTune(writer, "t1", "Sally Ann", key: "D") }
        let model = try await loaded(store)
        return try withExtendedLifetime(root) { try #require(model.view) }
    }

    @Test(
        arguments: [
            (Highlight.onRepeat(tuneID: "t1", plays: 11), "Sally Ann", HighlightContent.Action.open(.tune("t1"))),
            (.speedGain(tuneID: "t1", fromPercent: 60, toPercent: 100), "Sally Ann", .open(.tune("t1"))),
            (.mostLooped(sallyAnnLoop), "B part", .open(.tune("t1"))),
            (
                .mostLooped(PlayStats.LoopRow(loopID: "l2", tuneID: nil, label: "A part", startMs: 0, endMs: 1, ms: 1)),
                "A part", nil
            ),
        ] as [(Highlight, String, HighlightContent.Action?)])
    func playHighlightsShowACardThatOpensTheirTune(
        highlight: Highlight, value: String, action: HighlightContent.Action?
    ) async throws {
        let content = HighlightContent(highlight, view: try await sallyAnnView())
        #expect(content.value == value)
        #expect(content.action == action)
    }

    /// Play stats with one row in every list, or only the parts named.
    private static func playStats(_ kinds: Set<PlayTileKind> = Set(PlayTileKind.allCases), rows: Bool = true)
        -> PlayStats
    {
        PlayStats(
            mostPlayedByPlays: [],
            speed: kinds.contains(.speed)
                ? .init(
                    reachedFull: 1, belowFull: 1,
                    rows: rows ? [.init(tuneID: "t1", firstPercent: 60, latestPercent: 100)] : []) : nil,
            loops: kinds.contains(.loops)
                ? .init(totalMs: 600_000, loopCount: 1, rows: rows ? [sallyAnnLoop] : []) : nil,
            keys: kinds.contains(.keys)
                ? .init(keyCount: 1, shiftedOnly: 0, rows: rows ? [.init(key: "D", ms: 600_000, shiftedMs: 0)] : [])
                : nil,
            isolate: kinds.contains(.isolate)
                ? .init(sessions: 1, solo: 1, mute: 0, rows: rows ? [.init(tuneID: "t1", sessions: 1)] : []) : nil,
            links: kinds.contains(.links)
                ? .init(plays: 1, openedExternally: 0, rows: rows ? [.init(service: "youtube", plays: 1)] : []) : nil,
            skipped: kinds.contains(.skipped)
                ? .init(skipped: 1, rows: rows ? [.init(tuneID: "t1", skipped: 1, plays: 3)] : []) : nil)
    }

    @Test(arguments: [
        [PlayTileKind.speed, .loops, .keys, .isolate, .links, .skipped], [.keys], [.links, .skipped], [],
    ])
    func howYouPlayShowsATileOnlyForEachToolUsed(kinds: [PlayTileKind]) async throws {
        let tiles = PlayTile.tiles(Self.playStats(Set(kinds)), view: try await sallyAnnView())
        #expect(tiles.map(\.kind) == kinds)
    }

    @Test(arguments: [
        (PlayTileKind.speed, "t1" as String?), (.loops, "t1"), (.keys, nil), (.isolate, "t1"), (.links, nil),
        (.skipped, "t1"),
    ])
    func aListRowOpensItsTuneOrNothing(kind: PlayTileKind, tuneID: String?) async throws {
        let tile = try #require(PlayTile.tiles(Self.playStats([kind]), view: try await sallyAnnView()).first)
        #expect(tile.rows.map(\.tuneID) == [tuneID])
    }

    @Test func aTileWithNoRowsOpensNothing() async throws {
        let tiles = PlayTile.tiles(Self.playStats(rows: false), view: try await sallyAnnView())
        #expect(tiles.count == PlayTileKind.allCases.count)
        #expect(tiles.allSatisfy { $0.opens == false })
    }

    @Test func aMusicianWhoOnlyPlaysSeesNoSpeedLoopsOrIsolateTile() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann", key: "D")
            try writer.put(Recording(id: "r1", tuneID: "t1", source: "microphone", addedAt: noon, durationMs: 60_000))
            try writer.record(
                PlayEvent(context: "tune", startedAt: noon, listenedMs: 60_000, recordingID: "r1", tuneID: "t1"))
        }
        let model = try await loaded(store)
        let play = try #require(model.playStats)
        let kinds = PlayTile.tiles(play, view: try #require(model.view)).map(\.kind)
        #expect(kinds == [.keys])
        let sections = StatsSection.shown(
            try #require(model.periodStats), play: play, catalog: try #require(model.view).stats)
        #expect(sections.contains(.howYouPlay))
    }

    // Every value differs from the others, so a column the read drops or swaps changes one.
    @Test func playStatisticsReadEveryPlayColumnFromTheStore() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try addTune(writer, "t1", "Sally Ann", key: "D")
            try addTune(writer, "t2", "Whiskey Before Breakfast")
            try addTune(writer, "t3", "Kitchen Girl")
            for (recording, tune) in [("r1", "t1"), ("r2", "t2"), ("r3", "t3")] {
                try writer.put(
                    Recording(id: recording, tuneID: tune, source: "microphone", addedAt: noon, durationMs: 60_000))
            }
            try writer.put(
                RecordingLoop(
                    id: "loop1", createdAt: noon, recordingID: "r1", label: "B part", startMs: 4_000, endMs: 20_000,
                    color: 0))
            try writer.put(
                RecordingLoop(
                    id: "loop2", createdAt: noon, deletedAt: noon, recordingID: "r1", startMs: 0, endMs: 2_000,
                    color: 0))
            try writer.record(
                PracticeSession(
                    recordingID: "r1", tuneID: "t1", startedAt: minutesAfterNoon(0), durationMs: 300_000,
                    speedPercent: 80,
                    pitchCents: 100, loopIDs: ["loop1", "loop2"], isolate: Vocabulary.IsolateEffect.solo.rawValue))
            // An untimed play counts as a play but adds no speed and no time in its key.
            try writer.record(
                PlayEvent(
                    context: "tune", startedAt: minutesAfterNoon(5), listenedMs: 7_000, recordingID: "r1", tuneID: "t1",
                    timed: false))
            try writer.record(
                PlayEvent(
                    context: "tune", startedAt: minutesAfterNoon(10), listenedMs: 90_000, recordingID: "r1",
                    tuneID: "t1"))
            for (offset, skipped) in [(11, false), (12, true), (13, false)] {
                try writer.record(
                    PlayEvent(
                        context: Vocabulary.PlayContext.list.rawValue, startedAt: minutesAfterNoon(Int64(offset)),
                        listenedMs: 30_000, recordingID: "r2", tuneID: "t2", skipped: skipped))
            }
            try writer.record(
                PlayEvent(
                    context: "tune", startedAt: minutesAfterNoon(14), listenedMs: 45_000, linkID: "link1", tuneID: "t1",
                    timed: false, openedExternally: true, service: "youtube"))
            for (offset, repeated) in [(15, false), (16, true), (17, true)] {
                try writer.record(
                    PlayEvent(
                        context: "tune", startedAt: minutesAfterNoon(Int64(offset)), listenedMs: 60_000,
                        recordingID: "r3",
                        tuneID: "t3", repeated: repeated))
            }
        }
        let model = try await loaded(store)
        let play = try #require(model.playStats)
        #expect(
            play.mostPlayedByPlays == [
                .init(tuneID: "t1", plays: 4), .init(tuneID: "t3", plays: 3), .init(tuneID: "t2", plays: 2),
            ])
        #expect(
            play.speed
                == .init(
                    reachedFull: 1, belowFull: 1, rows: [.init(tuneID: "t1", firstPercent: 80, latestPercent: 100)]))
        #expect(
            play.loops
                == .init(
                    totalMs: 300_000, loopCount: 1,
                    rows: [
                        .init(
                            loopID: "loop1", tuneID: "t1", label: "B part", startMs: 4_000, endMs: 20_000, ms: 300_000)
                    ]))
        #expect(
            play.keys
                == .init(
                    keyCount: 2, shiftedOnly: 1,
                    rows: [
                        .init(key: "Eb", ms: 300_000, shiftedMs: 300_000), .init(key: "D", ms: 90_000, shiftedMs: 0),
                    ]
                ))
        #expect(play.isolate == .init(sessions: 1, solo: 1, mute: 0, rows: [.init(tuneID: "t1", sessions: 1)]))
        #expect(play.links == .init(plays: 1, openedExternally: 1, rows: [.init(service: "youtube", plays: 1)]))
        #expect(play.skipped == .init(skipped: 1, rows: [.init(tuneID: "t2", skipped: 1, plays: 3)]))
        let highlights = try #require(model.periodStats).highlights
        #expect(highlights.contains(.onRepeat(tuneID: "t3", plays: 3)))
    }

    @Test func howYouPlayIsAbsentWhenNoToolWasUsed() async throws {
        let root = TemporaryRoot()
        let model = try await loaded(try root.open())
        let sections = StatsSection.shown(
            try #require(model.periodStats), play: Self.playStats([]), catalog: try #require(model.view).stats)
        #expect(sections.contains(.howYouPlay) == false)
    }
}

@Suite("Play statistics copy")
struct PlayStatsCopyTests {
    private func playStats(
        speed: PlayStats.Speed? = nil, loops: PlayStats.Loops? = nil, keys: PlayStats.Keys? = nil,
        isolate: PlayStats.Isolate? = nil, links: PlayStats.Links? = nil, skipped: PlayStats.Skipped? = nil
    ) -> PlayStats {
        PlayStats(
            mostPlayedByPlays: [], speed: speed, loops: loops, keys: keys, isolate: isolate, links: links,
            skipped: skipped)
    }

    private let slowed = PlayStats.Speed(reachedFull: 0, belowFull: 3, rows: [])
    private let reached = PlayStats.Speed(reachedFull: 4, belowFull: 6, rows: [])
    private let loops = PlayStats.Loops(totalMs: 60_000, loopCount: 18, rows: [])
    private let keys = PlayStats.Keys(keyCount: 7, shiftedOnly: 2, rows: [])
    private let isolate = PlayStats.Isolate(sessions: 41, solo: 29, mute: 12, rows: [])
    private let links = PlayStats.Links(plays: 62, openedExternally: 14, rows: [])
    private let skipped = PlayStats.Skipped(skipped: 9, rows: [])

    @Test func headlineFollowsTheFallbackChain() {
        #expect(
            StatsCopy.howYouPlayHeadline(playStats(speed: reached, loops: loops, keys: keys))
                == "4 tunes up to full speed")
        #expect(StatsCopy.howYouPlayHeadline(playStats(speed: slowed, loops: loops, keys: keys)) == "18 loops played")
        #expect(StatsCopy.howYouPlayHeadline(playStats(speed: slowed, keys: keys)) == "7 keys")
        #expect(StatsCopy.howYouPlayHeadline(playStats(speed: slowed, isolate: isolate)) == "3 tunes slowed down")
        #expect(StatsCopy.howYouPlayHeadline(playStats(isolate: isolate, links: links)) == "41 times with Isolate")
        #expect(StatsCopy.howYouPlayHeadline(playStats(links: links, skipped: skipped)) == "62 link plays")
        #expect(StatsCopy.howYouPlayHeadline(playStats(skipped: skipped)) == "9 skips in lists")
        #expect(StatsCopy.howYouPlayHeadline(playStats()) == nil)
    }

    @Test func headlineUsesTheSingularAtOne() {
        let oneLoop = PlayStats.Loops(totalMs: 0, loopCount: 1, rows: [])
        let oneKey = PlayStats.Keys(keyCount: 1, shiftedOnly: 0, rows: [])
        #expect(
            StatsCopy.howYouPlayHeadline(playStats(speed: .init(reachedFull: 1, belowFull: 1, rows: [])))
                == "1 tune up to full speed")
        #expect(StatsCopy.howYouPlayHeadline(playStats(loops: oneLoop)) == "1 loop played")
        #expect(StatsCopy.howYouPlayHeadline(playStats(keys: oneKey)) == "1 key")
        #expect(
            StatsCopy.howYouPlayHeadline(playStats(speed: .init(reachedFull: 0, belowFull: 1, rows: [])))
                == "1 tune slowed down")
        #expect(
            StatsCopy.howYouPlayHeadline(playStats(isolate: .init(sessions: 1, solo: 1, mute: 0, rows: [])))
                == "1 time with Isolate")
        #expect(
            StatsCopy.howYouPlayHeadline(playStats(links: .init(plays: 1, openedExternally: 0, rows: [])))
                == "1 link play")
        #expect(StatsCopy.howYouPlayHeadline(playStats(skipped: .init(skipped: 1, rows: []))) == "1 skip in lists")
    }

    @Test func headlineReadsTheKeyCountNotTheRowCount() {
        let capped = PlayStats.Keys(keyCount: 9, shiftedOnly: 0, rows: [.init(key: "D", ms: 1, shiftedMs: 0)])
        #expect(StatsCopy.howYouPlayHeadline(playStats(keys: capped)) == "9 keys")
    }

    @Test(arguments: [("B part", "B part"), (nil, "0:32–0:48")] as [(String?, String)])
    func loopNameIsTheLabelElseItsTimeRange(label: String?, expected: String) {
        #expect(StatsCopy.loopName(label: label, startMs: 32_000, endMs: 48_000) == expected)
    }

    @Test(arguments: [(1, "1 play"), (48, "48 plays"), (1_204, "1,204 plays")])
    func countPlaysIsSingularAtOne(n: Int, expected: String) {
        #expect(StatsCopy.countPlays(n) == expected)
    }

    @Test(arguments: [
        (3_600_000, "1 h by pitch shift"), (9_000_000, "2 h 30 m by pitch shift"),
        (2_700_000, "45 min by pitch shift"), (3_660_000, "1 h 1 m by pitch shift"),
    ])
    func pitchShiftTimeDropsZeroMinutesOnWholeHours(ms: Int, expected: String) {
        #expect(StatsCopy.byPitchShift(ms) == expected)
    }

    @Test func speedTileReadsReachedFullElseSlowedDown() {
        #expect(StatsCopy.speedTileValue(reached) == "4 tunes")
        #expect(StatsCopy.speedTileDetail(reached) == "reached 100%")
        #expect(StatsCopy.speedTileValue(slowed) == "3 tunes")
        #expect(StatsCopy.speedTileDetail(slowed) == "slowed down")
    }

    @Test func keysTileNotesPitchShiftOnlyWhenAKeyNeedsIt() {
        #expect(StatsCopy.keysTileDetail(keys) == "2 only by pitch shift")
        #expect(StatsCopy.keysTileDetail(.init(keyCount: 3, shiftedOnly: 0, rows: [])) == nil)
    }

    @Test func linksTileNamesTheServiceFromTheProviderLabels() {
        #expect(StatsCopy.linksTileDetail(service: "youtube") == "Mostly YouTube")
        #expect(StatsCopy.linksTileDetail(service: "unknown_service") == "Mostly Link")
    }
}

@Suite("Stats charts")
struct StatsChartTests {
    @Test(arguments: [
        [0.0, 0, 0, 0],
        [0.0, 12, 0, 0, 3, 30, 2],
        [5.0],
        [1.0, 1, 40, 1, 1],
        [0.0, 0.001, 900, 899, 0],
    ])
    func sparklineControlPointsStayBetweenZeroAndTheHighest(_ values: [Double]) {
        let highest = values.max() ?? 0
        for segment in Sparkline.segments(values) {
            for point in [segment.start, segment.control1, segment.control2, segment.end] {
                #expect(!point.y.isNaN && !point.x.isNaN)
                #expect(point.y >= 0 && point.y <= highest)
            }
        }
        #expect(Sparkline.segments(values).count == max(values.count - 1, 0))
    }

    @Test func aSeriesMovesItsExtraValuesFromAndToZero() {
        let longer = StatsSeries(values: [4, 6, 8])
        let shorter = StatsSeries(values: [2])
        #expect((longer - shorter).values == [2, 6, 8])
        #expect((shorter + longer).values == [6, 6, 8])
    }

    @Test func aCardDrawsInOnceWhenItFirstEntersTheView() {
        var drawIn = StatsDrawIn()
        #expect(!drawIn.isDrawn(.tiles, reduceMotion: false))
        drawIn.visibilityChanged(.tiles, isVisible: false)
        #expect(!drawIn.isDrawn(.tiles, reduceMotion: false))
        drawIn.visibilityChanged(.tiles, isVisible: true)
        drawIn.visibilityChanged(.tiles, isVisible: false)
        // Scrolled away and back, it stays drawn rather than growing again.
        #expect(drawIn.isDrawn(.tiles, reduceMotion: false))
        #expect(!drawIn.isDrawn(.section(.places), reduceMotion: false))
        // Reduce Motion shows every card drawn, with nothing to grow.
        #expect(drawIn.isDrawn(.section(.places), reduceMotion: true))
    }

    /// A step of pointer or touch input over the chart.
    enum SelectionStep: Sendable, CustomTestStringConvertible {
        case tap(String?)
        case hover(String?)

        var testDescription: String {
            switch self {
            case .tap(let bar): "tap \(bar ?? "off the bars")"
            case .hover(let bar): "hover \(bar ?? "off the chart")"
            }
        }
    }

    @Test(arguments: [
        (steps: [SelectionStep.tap("2026-03")], shown: String?("2026-03")),
        (steps: [.tap("2026-03"), .tap("2026-03")], shown: nil),
        (steps: [.tap("2026-03"), .tap("2026-04")], shown: "2026-04"),
        (steps: [.tap("2026-03"), .tap(nil)], shown: "2026-03"),
        (steps: [.tap("2026-03"), .hover("2026-05")], shown: "2026-05"),
        (steps: [.tap("2026-03"), .hover("2026-05"), .hover(nil)], shown: "2026-03"),
        // A click ends with the pointer still on the bar, which keeps it selected.
        (steps: [.hover("2026-03"), .tap("2026-03")], shown: "2026-03"),
        // A second click on the hovered, selected bar clears it although the pointer stays there.
        (steps: [.hover("2026-03"), .tap("2026-03"), .tap("2026-03")], shown: nil),
        (steps: [.hover("2026-03"), .tap("2026-03"), .tap("2026-03"), .hover("2026-03")], shown: "2026-03"),
    ])
    func selectionFollowsTapsAndThePointer(steps: [SelectionStep], shown: String?) {
        var selection = OverTimeSelection()
        for step in steps {
            switch step {
            case .tap(let bar): selection.tap(bar)
            case .hover(let bar): selection.hover(bar)
            }
        }
        #expect(selection.shown == shown)
    }

    @Test func activityCalendarFillsTwelveMonthsAroundTheActiveDays() {
        let active = PeriodStats.ActivityDay(
            date: "2026-03-14", playingMs: 1, recordings: 0, tunesAdded: 0, statusChanges: 0, scanViews: 0,
            weightMs: 1, level: 2)
        let calendar = ActivityCalendar(
            .init(visible: true, start: "2026-01-01", end: "2026-10-04", activeDays: 1, days: [active]))
        #expect(calendar.months.map(\.month) == (1...12).map { String(format: "2026-%02d", $0) })
        #expect(calendar.days.count == 365)
        // 2026-01-01 is a Thursday and 2026-03-01 a Sunday.
        #expect(calendar.leadingBlanks == 4)
        #expect(calendar.months[2].leadingBlanks == 0)
        #expect(calendar.days.filter { $0.activity != nil }.map(\.date) == ["2026-03-14"])
        #expect(calendar.days.first(where: \.isAfterEnd)?.date == "2026-10-05")
    }

    @Test func aDaysCellChangesWithItsPartsAtTheSameLevel() {
        func calendar(playingMs: Int) -> ActivityCalendar {
            let day = PeriodStats.ActivityDay(
                date: "2026-03-14", playingMs: playingMs, recordings: 0, tunesAdded: 0, statusChanges: 0,
                scanViews: 0, weightMs: playingMs, level: 4)
            return ActivityCalendar(
                .init(visible: true, start: "2026-01-01", end: "2026-10-04", activeDays: 1, days: [day]))
        }
        let before = ActivityCard.cells(calendar(playingMs: 60_000).days, leadingBlanks: 0, today: "2026-10-04")
        let after = ActivityCard.cells(calendar(playingMs: 120_000).days, leadingBlanks: 0, today: "2026-10-04")
        #expect(before != after)
    }

    @Test(arguments: [
        (from: String?.none, delta: 1, to: "2026-10-04"),
        (from: "2026-10-01", delta: 7, to: "2026-10-04"),
        (from: "2026-01-03", delta: -7, to: "2026-01-01"),
        (from: "2026-03-14", delta: -1, to: "2026-03-13"),
    ])
    func keyboardMovesStayWithinThePeriod(from: String?, delta: Int, to: String) {
        let calendar = ActivityCalendar(
            .init(visible: true, start: "2026-01-01", end: "2026-10-04", activeDays: 0, days: []))
        #expect(calendar.date(from: from, movedBy: delta) == to)
    }

    @Test(arguments: [
        (point: CGPoint(x: 1, y: 1), byColumns: true, cell: Int?(0)),
        (point: CGPoint(x: 1, y: 25), byColumns: true, cell: 2),
        (point: CGPoint(x: 25, y: 1), byColumns: true, cell: 14),
        (point: CGPoint(x: 25, y: 1), byColumns: false, cell: 2),
        (point: CGPoint(x: 1, y: 25), byColumns: false, cell: 20),
        (point: CGPoint(x: -4, y: 1), byColumns: false, cell: nil),
    ])
    func aPointFindsTheCellUnderIt(point: CGPoint, byColumns: Bool, cell: Int?) {
        // 10 columns and 7 rows of 10-point cells, 2 points apart.
        let layout = HeatmapLayout(columns: 10, rows: 7, gap: 2, byColumns: byColumns)
        #expect(layout.cell(at: point, in: CGSize(width: 118, height: 82)) == cell)
    }

    @Test(arguments: [(0, 0), (1, 1), (25, 1), (26, 2), (50, 2), (75, 3), (76, 4), (100, 4)])
    func anHourStepsByItsShareOfTheBusiestHour(ms: Int, level: Int) {
        #expect(WhenYouPlayCard.level(ms, busiest: 100) == level)
    }

    @Test(arguments: [
        (measure: StatsMeasure.tunesAdded, value: 7, previous: 4, line: "▲ 3 vs 2025"),
        (measure: .recordings, value: 2, previous: 5, line: "▼ 3 vs 2025"),
        (measure: .recordings, value: 5, previous: 5, line: "0 vs 2025"),
        (measure: .timePlaying, value: 11_400_000, previous: 0, line: "▲ 3 h 10 m vs 2025"),
        (measure: .timePlaying, value: 30_000, previous: 0, line: "0 vs 2025"),
    ])
    func aChangeUnderTheShownUnitReadsAsNoChange(measure: StatsMeasure, value: Int, previous: Int, line: String) {
        #expect(StatsCopy.changeLine(measure, value: value, previous: previous, previousYear: 2025) == line)
    }
}
