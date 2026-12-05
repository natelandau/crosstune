import CrosstuneCommands
import CrosstuneDesign
import Foundation
import SwiftUI

/// The Highlights row: a tinted card per highlight the period holds, each with a label, a large
/// value, and one line of detail. The row scrolls sideways at compact width and fills one row at
/// regular width. Busiest day selects its day in Activity; the other cards open what they name.
struct HighlightsRow: View {
    let model: StatsModel
    let view: StatsView
    let stats: PeriodStats
    /// Scrolls sideways rather than filling one row.
    let compact: Bool

    @Environment(\.spacing) private var spacing
    @ScaledMetric(relativeTo: .body) private var cardWidth: CGFloat = 200

    var body: some View {
        let contents = stats.highlights.map { HighlightContent($0, view: view, stats: stats) }
        PageSection(StatsCopy.highlightsHeader) {
            if compact {
                ScrollView(.horizontal) {
                    cardRow(contents, width: cardWidth)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            } else {
                cardRow(contents, width: nil)
            }
        }
        // Keyed on the read too: a new read forgets which years show Activity, so the same day
        // is prepared again.
        .task(id: BusiestDayPreparation(read: view.readID, date: busiestDayToPrepare)) {
            if let busiestDayToPrepare { await model.prepareBusiestDay(busiestDayToPrepare) }
        }
    }

    /// The Busiest day in All time, whose year must be computed before the card knows whether
    /// that year shows a day to select.
    private var busiestDayToPrepare: String? {
        guard stats.period == .allTime else { return nil }
        return stats.highlights.lazy.compactMap { highlight -> String? in
            if case .busiestDay(let date, _) = highlight { date } else { nil }
        }.first
    }

    /// The cards side by side, each `width` wide or, with nil, an equal share of the row. Every
    /// card takes the tallest card's height.
    private func cardRow(_ contents: [HighlightContent], width: CGFloat?) -> some View {
        HStack(alignment: .top, spacing: spacing(10)) {
            ForEach(contents) { content in
                HighlightCard(content: content, model: model)
                    .frame(width: width)
                    .frame(maxWidth: width == nil ? .infinity : nil)
            }
        }
        .fixedSize(horizontal: width != nil, vertical: true)
    }
}

/// The read of the rows and the Busiest day whose year is prepared from it.
private struct BusiestDayPreparation: Hashable {
    let read: UUID
    let date: String?
}

/// What a highlight card shows and what a tap on it does.
struct HighlightContent: Identifiable {
    enum Action {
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

    init(_ highlight: Highlight, view: StatsView, stats: PeriodStats) {
        switch highlight {
        case .busiestDay(let date, let playingMs):
            // The highlight carries only the time playing; the rest of the day comes from Activity.
            let day = stats.activity.days.first { $0.date == date }
            self.init(
                id: "busiest_day:\(date)", systemImage: "calendar", color: .timePlaying,
                label: StatsCopy.busiestDayLabel,
                value: StatsCopy.dayLabel(date, today: view.today),
                detail: StatsCopy.busiestDayDetail(
                    playingMs: playingMs, recordings: day?.recordings ?? 0, tunesAdded: day?.tunesAdded ?? 0),
                action: .selectDay(date))
        case .longestRecording(let recordingID, let lengthMs):
            self.init(
                id: "longest_recording:\(recordingID)", systemImage: "mic.fill", color: .recordings,
                label: StatsCopy.longestRecordingLabel,
                value: StatsCopy.formatRecordingLength(lengthMs), detail: view.recordingTitles[recordingID] ?? nil,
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
                color: .tunesLearned, label: StatsCopy.rarityLine(rarity),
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
            case .selectDay(let date) where model.canSelectBusiestDay(date):
                Button {
                    model.selectBusiestDay(date)
                } label: {
                    face
                }
                .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.pressedOpacity))
            case .open(let target):
                StatsOpenLink(target: target) { face }
            case .selectDay, nil:
                // A Busiest day whose period shows no Activity has no day to select.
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
                    .foregroundStyle(.textSecondary)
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
                        .foregroundStyle(.textSecondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentMask()
                }
            }
        }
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
}

/// Opens a tune or a recording from the stats page: a tune in the split view's detail column, or
/// pushed onto the stack the page sits in. Outside the shell, as in the Mac Settings window, which
/// has no shell to show either in, the label only reads.
struct StatsOpenLink<Label: View>: View {
    let target: StatsTarget
    @ViewBuilder let label: Label

    @Environment(\.detailTune) private var detailTune
    @Environment(\.commands) private var commands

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
                    .environment(\.stackPath, nil)
            } label: {
                label
            }
            .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.pressedOpacity))
        case .recording(let id) where commands != nil:
            NavigationLink {
                StatsRecordingPage(recordingID: id)
            } label: {
                label
            }
            .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.pressedOpacity))
        default:
            label
        }
    }
}

/// A recording's page pushed over the stats page, which leaves by popping back to it.
private struct StatsRecordingPage: View {
    let recordingID: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        RecordingPage(recordingID: recordingID, parent: RecordingPageParent(showsClose: false) { dismiss() })
            // What the page opens is pushed over it, and the shell does not keep it.
            .environment(\.stackPath, nil)
    }
}
