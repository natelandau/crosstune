import CrosstuneCommands
import CrosstuneDesign
import CrosstuneRecordingActivity
import Foundation
import SwiftUI

/// The Highlights row: a tinted card per highlight the period holds, each with a label, a large
/// value, and one line of detail. The row scrolls sideways at compact width. At regular width the
/// cards fill one row when each has room for its value, else they go in rows of three. Busiest
/// day selects its day in Activity; the other cards open what they name.
struct HighlightsRow: View {
    let model: StatsModel
    let view: StatsView
    let stats: PeriodStats
    /// Scrolls sideways rather than filling one row.
    let compact: Bool

    @Environment(\.spacing) private var spacing
    @ScaledMetric(relativeTo: .body) private var cardWidth: CGFloat = 200
    /// The narrowest a card may be and still share one row with the others: room for a long word
    /// of a tune title at the value's size.
    @ScaledMetric(relativeTo: .title2) private var oneRowMinimumWidth: CGFloat = 160

    var body: some View {
        let contents = stats.highlights.map { HighlightContent($0, view: view) }
        PageSection(StatsCopy.highlightsHeader) {
            if compact {
                ScrollView(.horizontal) {
                    // One row at the cards' width, every card as tall as the tallest.
                    CardRowsLayout(
                        horizontalSpacing: spacing(10), verticalSpacing: spacing(10), columns: max(contents.count, 1)
                    ) {
                        ForEach(contents) { content in
                            HighlightCard(content: content, model: model)
                                .frame(width: cardWidth)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            } else {
                CardRowsLayout(
                    horizontalSpacing: spacing(10), verticalSpacing: spacing(10),
                    // Fewer than three cards each take an equal share of the row.
                    columns: min(3, max(contents.count, 1)), oneRowMinimumWidth: oneRowMinimumWidth,
                    oneRowNeedsIdealWidths: false
                ) {
                    ForEach(contents) { HighlightCard(content: $0, model: model) }
                }
            }
        }
    }
}

/// What a highlight card shows and what a tap on it does.
struct HighlightContent: Identifiable {
    enum Action: Equatable {
        /// Selects the day in Activity.
        case selectDay(String)
        case open(StatsTarget)
    }

    /// The highlight's kind and what it names, unique within a period.
    let id: String
    let systemImage: String
    let color: Palette.StatsColor
    let label: String
    let value: String?
    let detail: String?
    let action: Action?

    init(_ highlight: Highlight, view: StatsView) {
        switch highlight {
        case .busiestDay(let date, let playingMs, let recordings, let tunesAdded, let selectable):
            self.init(
                id: "busiest_day:\(date)", systemImage: "calendar", color: .timePlaying,
                label: StatsCopy.busiestDayLabel,
                value: StatsCopy.dayLabel(date, today: view.today),
                detail: StatsCopy.busiestDayDetail(
                    playingMs: playingMs, recordings: recordings, tunesAdded: tunesAdded),
                // A Busiest day whose year shows no Activity has no day to select.
                action: selectable ? .selectDay(date) : nil)
        case .longestRecording(let recordingID, let lengthMs):
            self.init(
                id: "longest_recording:\(recordingID)", systemImage: "mic.fill", color: .recordings,
                label: StatsCopy.longestRecordingLabel,
                value: RecordingActivityText.duration(of: Int64(lengthMs)),
                detail: view.recordingTitles[recordingID] ?? nil,
                action: .open(.recording(recordingID)))
        case .mostRecorded(let tuneID, let count):
            self.init(
                id: "most_recorded:\(tuneID)", systemImage: "music.note", color: .tunesAdded,
                label: StatsCopy.mostRecordedLabel,
                value: view.tuneTitles[tuneID], detail: StatsCopy.countRecordings(count), action: .open(.tune(tuneID)))
        case .recorded(let totalMs, let equivalence):
            self.init(
                id: "recorded", systemImage: "waveform", color: .recordings, label: StatsCopy.recordedLabel,
                value: StatsCopy.recordedTotal(totalMs),
                detail: equivalence.map {
                    equivalenceText($0, tuneTitle: $0.tuneID.flatMap { view.tuneTitles[$0] })
                },
                action: nil)
        case .rarity(let rarity):
            self.init(
                id: "rarity:\(rarity.tuneID):\(rarity.attribute):\(rarity.value)", systemImage: "star.fill",
                color: .tunesLearned, label: StatsCopy.rarityLine(rarity, played: Set(view.input.instruments)),
                value: view.tuneTitles[rarity.tuneID],
                detail: Self.addedDate(rarity.tuneID, input: view.input).map(StatsCopy.addedMonthLine),
                action: .open(.tune(rarity.tuneID)))
        case .onThisDay(let line):
            let title = view.title(for: line)
            let isRecording = line.kind == .firstRecording || line.kind == .recording
            self.init(
                id: "on_this_day:\(line.kind):\(line.id)", systemImage: "clock.arrow.circlepath",
                color: .people, label: StatsCopy.onThisDayLabel, value: title,
                detail: StatsCopy.onThisDayLine(line, title: title),
                action: .open(isRecording ? .recording(line.id) : .tune(line.id)))
        case .onRepeat(let tuneID, let plays):
            self.init(
                id: "on_repeat:\(tuneID)", systemImage: "repeat.1", color: .timePlaying,
                label: StatsCopy.onRepeatLabel, value: view.tuneTitles[tuneID],
                detail: StatsCopy.playsInARow(plays), action: .open(.tune(tuneID)))
        case .speedGain(let tuneID, let fromPercent, let toPercent):
            self.init(
                id: "speed_gain:\(tuneID)", systemImage: "gauge.with.dots.needle.67percent", color: .timePlaying,
                label: StatsCopy.speedGainLabel, value: view.tuneTitles[tuneID],
                detail: StatsCopy.speedChange(from: fromPercent, to: toPercent), action: .open(.tune(tuneID)))
        case .mostLooped(let loop):
            self.init(
                id: "most_looped:\(loop.loopID)", systemImage: "repeat", color: .timePlaying,
                label: StatsCopy.mostLoopedLabel,
                value: StatsCopy.loopName(label: loop.label, startMs: loop.startMs, endMs: loop.endMs),
                detail: StatsCopy.mostLoopedDetail(tuneTitle: loop.tuneID.flatMap { view.tuneTitles[$0] }, ms: loop.ms),
                // A loop whose recording has no tune has nothing to open.
                action: loop.tuneID.map { .open(.tune($0)) })
        }
    }

    private init(
        id: String, systemImage: String, color: Palette.StatsColor, label: String, value: String?, detail: String?,
        action: Action?
    ) {
        self.id = id
        self.systemImage = systemImage
        self.color = color
        self.label = label
        self.value = value
        self.detail = detail
        self.action = action
    }

    /// The local date the musician added a tune, or nil for a tune not in the catalog.
    private static func addedDate(_ tuneID: String, input: StatsInput) -> String? {
        guard let entry = input.userTunes.first(where: { $0.tuneID == tuneID && $0.deletedAt == nil }),
            let zone = TimeZone(identifier: input.timeZone)
        else { return nil }
        return localDate(entry.createdAt, in: zone)
    }
}

private struct HighlightCard: View {
    let content: HighlightContent
    let model: StatsModel

    @Environment(\.colorScheme) private var scheme
    @Environment(\.spacing) private var spacing
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 132

    var body: some View {
        Group {
            switch content.action {
            case .selectDay(let date):
                Button {
                    model.selectBusiestDay(date)
                } label: {
                    face
                }
                .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.pressedOpacity))
            case .open(let target):
                StatsOpenLink(target: target) { face }
            case nil:
                face
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var face: some View {
        let shape = RoundedRectangle(cornerRadius: PageStyle.surfaceRadius)
        return VStack(alignment: .leading, spacing: spacing(12)) {
            HStack(spacing: spacing(8)) {
                StatsIconSquare(systemImage: content.systemImage, color: content.color)
                Text(content.label)
                    .font(.platform(.footnote))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: spacing(2)) {
                if let value = content.value {
                    Text(value)
                        .font(.platform(.title2, mac: .readout).weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        // Most values and details name a tune or a recording.
                        .contentMask()
                }
                if let detail = content.detail {
                    Text(detail)
                        .font(PageStyle.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentMask()
                }
            }
        }
        // Secondary text falls under 4.5:1 on the tint, so every line is primary.
        .foregroundStyle(.textPrimary)
        .multilineTextAlignment(.leading)
        .padding(PageStyle.startCardPadding)
        .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: .infinity, alignment: .topLeading)
        .background(StatsStyle.highlightCard(Palette.stats(content.color, scheme: scheme)), in: shape)
        .contentShape(shape)
    }
}

/// What a stats item opens: a tune or a recording.
enum StatsTarget: Hashable {
    case tune(String)
    case recording(String)

    /// The action that opens this recording's page where the shell shows recordings, reported as
    /// asked for from the stats page. Nil for a tune, and outside the shell, where `open` is nil.
    @MainActor func recordingOpen(with open: RecordingPageOpener?) -> (@MainActor () -> Void)? {
        guard case .recording(let id) = self, let open else { return nil }
        return { open(id, source: .stats) }
    }
}

/// Opens a tune or a recording from the stats page: a tune in the split view's detail column, or
/// pushed onto the stack the page sits in, and a recording's page through the shell. Outside the
/// shell, as in the Mac Settings window, which has no shell to show either in, the label only reads.
struct StatsOpenLink<Label: View>: View {
    let target: StatsTarget
    @ViewBuilder let label: Label

    @Environment(\.detailTune) private var detailTune
    @Environment(\.commands) private var commands
    @Environment(\.openRecordingPage) private var openRecordingPage

    var body: some View {
        switch target {
        case .tune(let id) where detailTune != nil:
            // The split view shows the tune in its detail column rather than pushing it.
            Button {
                detailTune?.value = id
            } label: {
                label
            }
            .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.pressedOpacity))
        case .tune(let id) where commands != nil:
            // A destination link, not a value, as in OpensList: the stacks Stats opens in hold
            // no path for a tune, and the Lists tab's path holds at most one list.
            NavigationLink {
                TuneScreen(tuneID: id)
                    .clearsPadBottomBar()
                    .environment(\.stackPath, nil)
            } label: {
                label
            }
            .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.pressedOpacity))
        case .recording:
            if let openRecording = target.recordingOpen(with: openRecordingPage) {
                Button {
                    openRecording()
                } label: {
                    label
                }
                .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.pressedOpacity))
            } else {
                label
            }
        default:
            label
        }
    }
}
