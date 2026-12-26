import CrosstuneAnalytics
import CrosstuneDesign
import SwiftUI

/// The row shape recordings and links share: the title, a second line, the site an imported
/// recording came from, the tune line for a filed recording, a red line for a transfer error, and
/// at the trailing edge a slot holding the item's state glyph, or Retry in its place. At the
/// accessibility text sizes Retry goes under the text.
///
/// The row is the control. Its spoken name is its actionLabel plus the lines it shows. A row that
/// opens a page is instead two controls: the row opens the page, and the glyph in the action slot
/// keeps the action, spoken as the actionLabel and the title.
public struct MediaRow: View {
    /// The line under the title.
    public enum SecondLine {
        /// Metadata, already joined.
        case text(String)
        /// Metadata in parts, shown with middle dots between them.
        case parts([String])
        /// A link out: its visible text, where it goes, and its spoken name.
        case link(String, URL, name: String)
    }

    /// The retry a stuck row offers: its spoken name and what it does.
    public struct Retry {
        public let name: String
        public let action: () -> Void

        public init(name: String, action: @escaping () -> Void) {
            self.name = name
            self.action = action
        }
    }

    /// The line naming the site an imported recording came from, which opens its page there.
    public struct SourceLine: Equatable {
        public let title: String
        public let url: URL

        public init(title: String, url: URL) {
            self.title = title
            self.url = url
        }

        /// The line's spoken name, the one the Open on action carries.
        public var name: String { RecordingRowActions.openOn(title) }
    }

    /// The line naming a filed recording's tune, which opens the tune.
    public struct TuneLine {
        public let title: String
        public let action: () -> Void

        public init(title: String, action: @escaping () -> Void) {
            self.title = title
            self.action = action
        }

        /// The line's spoken name, which says it leads to the tune.
        public var name: String { RecordingsListText.openTune(title) }
    }

    private let glyph: MediaGlyph
    private let title: String
    private let secondLine: SecondLine?
    /// Follows the meta on its line, or stands above the link out on a link's row.
    private let keyTunings: MediaKeyTunings?
    private let actionLabel: String?
    private let action: (() -> Void)?
    private let open: (() -> Void)?
    private let sourceLine: SourceLine?
    private let tuneLine: TuneLine?
    private let error: String?
    private let notice: String?
    private let retry: Retry?
    /// Spoken after the lines the row shows, and not shown.
    private let spokenState: String?
    /// Marks the row its tune plays first in lists, after the title.
    private let isPinned: Bool
    /// The row the player is on: its title in the accent, and its time in place of its meta.
    private let isCurrent: Bool
    /// The gap between a line's text and its glyph. Every row line that pairs the two uses it.
    static let lineGlyphSpacing: CGFloat = 4
    /// How far a row that cannot act fades.
    static let dimmedOpacity = 0.6
    private let isDimmed: Bool
    /// A faded row fades all but its notice, which says why it cannot act and so stays readable.
    private var fade: Double { isDimmed ? Self.dimmedOpacity : 1 }

    private let metrics = RowSlotMetrics()
    @Environment(\.spacing) private var spacing
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    @Environment(\.mediaRowGlyphSize) private var glyphBase
    @Environment(PlayerModel.self) private var player: PlayerModel?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    /// `actionLabel` names what the row does or would do, "Play" or
    /// "Downloading"; with no `action` the row is inert. `open`, when set, is the row's own press,
    /// and `action` moves to the glyph in the action slot. `dimmed` marks a row whose control
    /// cannot act right now, such as a download offline. `isPinned` marks the row its tune plays
    /// first; `isCurrent` the row the player is on.
    public init(
        glyph: MediaGlyph, title: String, secondLine: SecondLine?, keyTunings: MediaKeyTunings? = nil,
        actionLabel: String? = nil, action: (() -> Void)? = nil, open: (() -> Void)? = nil,
        sourceLine: SourceLine? = nil, tuneLine: TuneLine? = nil, error: String? = nil, notice: String? = nil,
        retry: Retry? = nil, spokenState: String? = nil, dimmed: Bool = false, isPinned: Bool = false,
        isCurrent: Bool = false
    ) {
        self.glyph = glyph
        self.title = title
        self.secondLine = secondLine
        self.keyTunings = keyTunings
        self.actionLabel = actionLabel
        self.action = action
        self.open = open
        self.sourceLine = sourceLine
        self.tuneLine = tuneLine
        self.error = error
        self.notice = notice
        self.retry = retry
        self.spokenState = spokenState
        isDimmed = dimmed
        self.isPinned = isPinned
        self.isCurrent = isCurrent
    }

    /// The row control's spoken name: the actionLabel and the lines it shows, a comma between
    /// lines.
    nonisolated public static func accessibilityName(actionLabel: String?, title: String, details: [String]) -> String {
        let first = actionLabel.map { "\($0) \(title)" } ?? title
        return ([first] + details).joined(separator: ", ")
    }

    public var body: some View {
        // One clock for the playing row's time and its spoken value. Only the current row reads
        // the player, so a play or pause redraws no other row.
        let isPlaying = isCurrent && player.map { PlayerPlayState($0).isPlaying } == true
        let showsTime = metaParts != nil
        PlayingRowClock(isCurrent: isCurrent, isNeeded: showsTime || voiceOverEnabled) {
            rowBody(isPlaying: isPlaying)
        }
    }

    private func rowBody(isPlaying: Bool) -> some View {
        HStack(alignment: .center, spacing: spacing(4)) {
            MediaRowLines(
                title: title, metaParts: metaParts, keyTunings: keyTunings, notice: notice, error: error, fade: fade,
                isPinned: isPinned, isCurrent: isCurrent
            ) {
                ForEach(lineControls) { control in
                    innerControl(control)
                        .opacity(fade)
                }
            } footer: {
                if let retry, dynamicTypeSize.isAccessibilitySize {
                    // Beside the text it would leave a column too narrow for whole words.
                    retryButton(retry)
                        .textButtonAlignedToLeadingEdge()
                        .opacity(fade)
                }
            }
            Spacer(minLength: 0)
            Group {
                if let retry {
                    // Retry stands where the glyph would, so a stuck row's text ends on the same
                    // edge as its neighbors' and the slot never holds two controls.
                    if !dynamicTypeSize.isAccessibilitySize { retryButton(retry) }
                } else if open != nil {
                    slotControl
                        .environment(\.rowGlyphBase, glyphBase)
                } else {
                    glyphSlot
                        .environment(\.rowGlyphBase, glyphBase)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .opacity(fade)
        }
        #if os(macOS)
            .frame(minHeight: MacStyle.mediaRowMinHeight)
        #endif
        // The whole row answers a tap, under the link out and Retry, which keep their own.
        .background { rowControl(isPlaying: isPlaying) }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func rowControl(isPlaying: Bool) -> some View {
        // A row that opens a page presses to open it, and its slot keeps the action.
        if let press = open ?? action {
            Button(action: press) { Color.clear.contentShape(.rect) }
                .buttonStyle(.labelOnly)
                .accessibilityLabel(rowName)
                .accessibilityValue(playingValue(isPlaying: isPlaying))
        } else {
            Color.clear
                .accessibilityElement()
                .accessibilityLabel(rowName)
                .accessibilityValue(playingValue(isPlaying: isPlaying))
        }
    }

    /// The playing row's spoken state, then its time while VoiceOver runs; nothing for any other
    /// row.
    private func playingValue(isPlaying: Bool) -> String {
        guard isCurrent, let player else { return "" }
        let transport = voiceOverEnabled ? player.transport : nil
        return Self.playingValue(isPlaying: isPlaying, elapsed: transport?.elapsed, duration: transport?.duration)
    }

    /// What VoiceOver says of the row the player is on: whether it plays, then its time when the
    /// player knows its length, as the row shows it.
    nonisolated static func playingValue(isPlaying: Bool, elapsed: Double?, duration: Double?) -> String {
        let state = isPlaying ? MediaText.playing : MediaText.paused
        guard let elapsed, let duration, duration > 0 else { return state }
        return "\(state), \(ScrubDrag.positionText(elapsed, duration: duration))"
    }

    /// The second line's metadata, nil for a link out and for a row with no second line.
    private var metaParts: [String]? {
        switch secondLine {
        case .text(let text): [text]
        case .parts(let parts): parts
        case .link, nil: nil
        }
    }

    /// A control inside the row, over the row's own.
    enum InnerControl: Identifiable {
        case linkOut(String, URL, name: String)
        case sourceLine(SourceLine)
        case tuneLine(TuneLine)
        case retry(Retry)

        var name: String {
            switch self {
            case .linkOut(_, _, let name): name
            case .sourceLine(let line): line.name
            case .tuneLine(let line): line.name
            case .retry(let retry): retry.name
            }
        }

        /// The control's kind, which a row holds at most one of.
        var id: String {
            switch self {
            case .linkOut: "linkOut"
            case .sourceLine: "sourceLine"
            case .tuneLine: "tuneLine"
            case .retry: "retry"
            }
        }
    }

    /// The row's inner controls in reading order. The body draws them from this list, so
    /// ``controlNames`` names what the row shows.
    var innerControls: [InnerControl] {
        var controls: [InnerControl] = []
        if case .link(let text, let url, let name) = secondLine { controls.append(.linkOut(text, url, name: name)) }
        if let sourceLine { controls.append(.sourceLine(sourceLine)) }
        if let tuneLine { controls.append(.tuneLine(tuneLine)) }
        if let retry { controls.append(.retry(retry)) }
        return controls
    }

    /// The controls among the row's lines. Retry sits at the trailing edge instead, or under every
    /// line at the accessibility text sizes.
    private var lineControls: [InnerControl] {
        innerControls.filter {
            if case .retry = $0 { return false }
            return true
        }
    }

    /// Whether the lines under the meta stack, each with a target of its own height. One line's
    /// target reaches into the space around it without growing the row; two that reach that way
    /// would overlap, and the later one would take the earlier one's taps.
    var stacksLineControls: Bool { lineControls.count > 1 }

    /// Whether a line's target stops at the line above it. On the Mac it also does under key and
    /// tunings: they describe the recording, so the row takes their clicks, and a pointer is
    /// exact enough to tell the two lines apart.
    private var stopsAtLineAbove: Bool {
        #if os(macOS)
            stacksLineControls || keyTunings != nil
        #else
            stacksLineControls
        #endif
    }

    /// The press of a site or tune line. Alone, the line also takes the space around its text: down
    /// by the row's inset, to the row's edge where no notice is under it, and up to just short of the
    /// middle of the line above, so a press aimed at the details still opens the recording.
    private var linkLineStyle: RowButtonStyle {
        #if os(macOS)
            let above = MacStyle.mediaLinkReachAbove
            let below = RecordingRows.macRowInset
        #else
            let above = spacing.rowInset
            let below = spacing.rowInset
        #endif
        return .rowLine(reachAbove: stopsAtLineAbove ? 0 : above, below: stacksLineControls ? 0 : below)
    }

    @ViewBuilder private func innerControl(_ control: InnerControl) -> some View {
        switch control {
        case .linkOut(let text, let url, let name): linkOut(text, url: url, name: name)
        case .sourceLine(let line): sourceLineButton(line)
        case .tuneLine(let line): tuneLineButton(line)
        case .retry(let retry): retryButton(retry)
        }
    }

    /// A line of text that opens a page outside the app.
    private func linkOut(_ text: String, url: URL, name: String) -> some View {
        Link(destination: url) {
            HStack(spacing: Self.lineGlyphSpacing) {
                Text(text)
                Image(systemName: "arrow.up.right")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            .font(Self.lineFont)
            #if os(macOS)
                .macHoverAccent()
            #endif
            .lineTarget(stacked: stopsAtLineAbove, reach: 12)
        }
        .buttonStyle(.labelOnly)
        #if !os(macOS)
            .foregroundStyle(Palette.accent)
        #endif
        .accessibilityLabel(name)
    }

    /// Opens the page outside the app. Drawn as the tune line is, as wide as its text.
    private func sourceLineButton(_ line: SourceLine) -> some View {
        Button {
            openURL(line.url)
        } label: {
            HStack(spacing: Self.lineGlyphSpacing) {
                Text(line.title)
                    .contentMask()
                    .multilineTextAlignment(.leading)
                Image(systemName: "arrow.up.right.square")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            .font(Self.smallFont)
            #if os(macOS)
                .macHoverAccent()
            #else
                .foregroundStyle(.textSecondary)
            #endif
            .lineTarget(stacked: stacksLineControls)
        }
        .buttonStyle(linkLineStyle)
        .accessibilityLabel(line.name)
    }

    /// Its own control over the row's, so a press on the tune's name opens the tune rather than
    /// the recording. Only as wide as its text, leaving the rest of the line to the row.
    private func tuneLineButton(_ line: TuneLine) -> some View {
        Button(action: line.action) {
            HStack(spacing: Self.lineGlyphSpacing) {
                Text(line.title)
                    .contentMask()
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.right")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            .font(Self.smallFont)
            #if os(macOS)
                .macHoverAccent()
            #else
                .foregroundStyle(.textSecondary)
            #endif
            .lineTarget(stacked: stacksLineControls)
        }
        .buttonStyle(linkLineStyle)
        .accessibilityLabel(line.name)
    }

    private func retryButton(_ retry: Retry) -> some View {
        Button(action: retry.action) {
            Text(MediaText.retry)
                // On the label, since a frame outside a Button never widens what it hit-tests.
                .frame(minWidth: metrics.width)
        }
        .buttonStyle(.text(oneLine: true))
        #if os(macOS)
            .controlSize(.small)
        #endif
        .accessibilityLabel(retry.name)
    }

    /// The spoken names of the row's control and of each control inside it, in reading order.
    var controlNames: [String] {
        let slot = slotIsControl ? [slotName ?? title] : []
        return [rowName] + innerControls.map(\.name) + slot
    }

    private var rowName: String {
        var details: [String] = []
        if let metaParts { details.append(RecordingRowContent.joinedMeta(metaParts)) }
        details += keyTunings?.spoken ?? []
        if let notice { details.append(notice) }
        if let error { details.append(error) }
        if let spokenState { details.append(spokenState) }
        if isPinned { details.append(PlaySourceText.playsFirst) }
        guard open == nil else { return Self.accessibilityName(actionLabel: nil, title: title, details: details) }
        return Self.accessibilityName(actionLabel: actionLabel, title: title, details: details)
    }

    /// Whether the action slot is a control of its own: in a row that opens a page, a glyph with
    /// an action. A progress ring or an empty slot only shows.
    private var slotIsControl: Bool {
        open != nil && retry == nil && action != nil && glyph != .downloading && glyph != .none
    }

    /// The action slot's spoken name in a row that opens a page, "Play Jam", or nil for a slot
    /// with nothing to say.
    private var slotName: String? {
        guard let actionLabel else { return nil }
        return Self.accessibilityName(actionLabel: actionLabel, title: title, details: [])
    }

    #if os(macOS)
        private static let lineFont = MacStyle.secondary
        private static let smallFont = MacStyle.secondary
    #else
        private static let lineFont = Font.subheadline
        private static let smallFont = Font.footnote
    #endif

    private var glyphSlot: some View {
        RowDownloadGlyph(isDownloading: glyph == .downloading, readySymbol: glyph == .play ? glyph.systemName : nil) {
            settledGlyphSlot
        }
    }

    @ViewBuilder private var settledGlyphSlot: some View {
        switch glyph {
        case .downloading:
            RowActionSlot.empty(holdingGlyphHeight: false)
        case .none:
            // A row with no glyph keeps the slot, so its text ends on its neighbors' edge.
            RowActionSlot.empty(holdingGlyphHeight: false)
        case .attention, .waiting:
            RowActionSlot { symbol.foregroundStyle(.textSecondary) }
        case .play, .stop, .download:
            RowActionSlot { symbol.foregroundStyle(.textPrimary) }
        }
    }

    /// The action slot of a row that opens a page: the glyph is its own control, so a press on it
    /// acts without opening the page. One download glyph holds both the control and the plain
    /// glyph, so a finished download's handoff survives the switch from one to the other.
    private var slotControl: some View {
        MediaSlotControl(glyph: glyph, title: title, name: slotName, action: slotIsControl ? action : nil) {
            settledGlyphSlot
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(slotName ?? "")
        }
        .allowsHitTesting(slotIsControl)
        .accessibilityHidden(!slotIsControl && slotName == nil)
    }

    @ViewBuilder private var symbol: some View {
        if let name = glyph.systemName { RowGlyphImage(systemName: name) }
    }
}

/// A media row's lines: the title, the meta or the playing time with any key and tunings,
/// `lines`, the notice, the error, then `footer`. Every row that shows a recording's lines draws
/// them through this, so their fonts, fading, and notice match. The lines only show; a press on
/// them reaches the row under them.
struct MediaRowLines<Lines: View, Footer: View>: View {
    let title: String
    let metaParts: [String]?
    var keyTunings: MediaKeyTunings? = nil
    let notice: String?
    let error: String?
    /// The opacity of every line but the notice, which says why the row cannot act and so stays
    /// readable.
    let fade: Double
    var isPinned = false
    let isCurrent: Bool
    @ViewBuilder let lines: Lines
    @ViewBuilder let footer: Footer

    @Environment(\.spacing) private var spacing
    @Environment(\.mediaNoticeInHeading) private var noticeInHeading

    var body: some View {
        VStack(alignment: .leading, spacing: spacing.rowLineGap) {
            HStack(spacing: spacing(4)) {
                Text(title)
                    .contentMask()
                    .font(.platform(.body))
                    .modifier(CurrentTitle(isCurrent: isCurrent))
                if isPinned {
                    Image(systemName: RowAction.playFirst.systemImage)
                        .font(.platform(.footnote))
                        .foregroundStyle(.textSecondary)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .opacity(fade)
            if metaParts != nil || keyTunings != nil {
                Group {
                    if let keyTunings {
                        MediaKeyTuningsLine(metaParts: metaParts, keyTunings: keyTunings, isCurrent: isCurrent)
                    } else if let metaParts {
                        PlayingRowMeta(meta: RecordingRowContent.joinedMeta(metaParts), isCurrent: isCurrent)
                    }
                }
                .font(.platform(.subheadline))
                .monospacedDigit()
                .foregroundStyle(.textSecondary)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .opacity(fade)
            }
            lines
            if let notice, !noticeInHeading {
                Text(notice)
                    .font(.platform(.footnote))
                    .foregroundStyle(.textSecondary)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if let error {
                Text(error)
                    .font(.platform(.footnote))
                    .foregroundStyle(Palette.danger)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .opacity(fade)
            }
            footer
        }
    }
}

extension MediaRowLines where Footer == EmptyView {
    init(
        title: String, metaParts: [String]?, notice: String?, error: String?, fade: Double, isCurrent: Bool,
        @ViewBuilder lines: () -> Lines
    ) {
        self.init(
            title: title, metaParts: metaParts, notice: notice, error: error, fade: fade, isCurrent: isCurrent,
            lines: lines, footer: { EmptyView() })
    }
}

/// A row's meta or playing time, then its key and tunings, as one line that wraps between them.
private struct MediaKeyTuningsLine: View {
    let metaParts: [String]?
    let keyTunings: MediaKeyTunings
    let isCurrent: Bool

    @Environment(\.spacing) private var spacing
    @Environment(PlayerModel.self) private var player: PlayerModel?

    var body: some View {
        let words = keyTunings.words
        FlowLayout(spacing: spacing(4), lineSpacing: spacing.rowLineGap) {
            let time = PlayingRowMeta.time(of: player, isCurrent: isCurrent)
            ForEach(Array(MediaKeyTunings.metaParts(metaParts, time: time).enumerated()), id: \.offset) { _, part in
                Text(part + MediaKeyTunings.trailingDot)
            }
            if let key = keyTunings.key {
                // One item, so the pill never ends a line with its tuning on the next.
                HStack(spacing: spacing(4)) {
                    // Fixed, or the stack takes the pill's padding to fit the word beside it.
                    KeyPill(key.key, suffix: key.suffix, size: .compact).fixedSize()
                    if let first = words.first { Text(first) }
                }
            }
            ForEach(Array(words.enumerated().dropFirst(keyTunings.key == nil ? 0 : 1)), id: \.offset) { _, word in
                Text(word)
            }
        }
    }
}

/// A media row's action slot as a control of its own: the glyph as a button that runs `action`,
/// the download's ring while it downloads, or `placeholder` when there is no action. One download
/// glyph holds both the button and the placeholder, so a finished download's handoff survives the
/// switch from one to the other.
struct MediaSlotControl<Placeholder: View>: View {
    let glyph: MediaGlyph
    let title: String
    /// The button's and the ring's spoken name, "Play Jam", or nil to name the button by `title`.
    let name: String?
    let action: (() -> Void)?
    @ViewBuilder let placeholder: Placeholder

    var body: some View {
        RowDownloadGlyph(
            isDownloading: glyph == .downloading, readySymbol: glyph == .play ? glyph.systemName : nil,
            ringLabel: name ?? ""
        ) {
            if let action, let symbol = glyph.systemName {
                RowActionSlot {
                    RowSlotButton(action: action) {
                        RowGlyphImage(systemName: symbol).foregroundStyle(.textPrimary)
                    }
                    .accessibilityLabel(name ?? title)
                    #if os(macOS)
                        .help(name ?? title)
                    #endif
                }
            } else {
                placeholder
            }
        }
    }
}

/// Redraws a row while the player plays its item, so its time counts up. Every other row's
/// clock stays paused and never reads the player, so a play or pause redraws no other row. Wrap
/// any row that shows ``PlayingRowMeta``.
struct PlayingRowClock<Content: View>: View {
    let isCurrent: Bool
    /// False when the row shows no time and no one listens for it, which also pauses the clock.
    var isNeeded = true
    @ViewBuilder let content: () -> Content

    @Environment(PlayerModel.self) private var player: PlayerModel?

    var body: some View {
        let timeRuns = isCurrent && player?.transport?.isPlaying == true
        TimelineView(.animation(minimumInterval: 0.5, paused: !(timeRuns && isNeeded))) { _ in
            content()
        }
    }
}

/// A row's meta line, or on the row the player is on, its time, "1:12 of 3:04", with digits
/// that do not shift. The meta shows until the player knows the length.
struct PlayingRowMeta: View {
    let meta: String
    let isCurrent: Bool

    @Environment(PlayerModel.self) private var player: PlayerModel?

    var body: some View {
        Text(Self.time(of: player, isCurrent: isCurrent) ?? meta)
    }

    /// The time of the row the player is on, or nil for any other row and until the player knows
    /// the length.
    static func time(of player: PlayerModel?, isCurrent: Bool) -> String? {
        guard isCurrent, let transport = player?.transport, let duration = transport.duration, duration > 0 else {
            return nil
        }
        return ScrubDrag.positionText(transport.elapsed, duration: duration)
    }
}

/// The playing row's title in the accent; any other row's keeps the style around it.
struct CurrentTitle: ViewModifier {
    let isCurrent: Bool

    func body(content: Content) -> some View {
        if isCurrent {
            content.foregroundStyle(Palette.accent)
        } else {
            content
        }
    }
}

extension EnvironmentValues {
    /// True where a section says its rows' notice once, so each row only speaks it.
    @Entry var mediaNoticeInHeading = false
    /// The action glyph's size in a media row at the default text size.
    @Entry var mediaRowGlyphSize = PageStyle.mediaRowGlyphSize
}

extension View {
    /// The hit area of a line inside a row. Stacked, each line is a full tap target tall on iPhone
    /// and iPad, which grows the row, and its own height on the Mac. Alone, it reaches `reach` past
    /// the text without growing the row, where its button's style takes presses across its label's
    /// content shape. A borderless style does not: it takes its reach in ``RowButtonStyle``.
    fileprivate func lineTarget(stacked: Bool, reach: CGFloat = 0) -> some View {
        Group {
            if stacked {
                #if os(macOS)
                    // A pointer needs no 44 point target, so stacked lines keep their own height.
                    self.contentShape(.rect)
                #else
                    self.frame(minHeight: minimumTapTarget).contentShape(.rect)
                #endif
            } else {
                self.hitOutset(.vertical, by: reach)
            }
        }
    }
}

extension MediaRow {
    /// A recording's row. `sourceLine` names the site an import came from; `tuneLine` names a
    /// filed recording's tune when no heading above does. `open` runs a press on the row, which
    /// opens the recording's page; `perform` runs what a press on the action slot does; `onRetry`
    /// runs Retry.
    public init(
        recording row: RecordingRowContent, keyTunings: MediaKeyTunings? = nil, sourceLine: SourceLine? = nil,
        tuneLine: TuneLine? = nil, open: @escaping () -> Void, perform: @escaping (RecordingRowContent.Tap) -> Void,
        onRetry: @escaping (RecordingText.Retry) -> Void, isPinned: Bool = false, isCurrent: Bool = false
    ) {
        self.init(
            glyph: row.glyph, title: row.title, secondLine: .parts(row.metaParts), keyTunings: keyTunings,
            actionLabel: row.actionLabel, action: row.tap.map { tap in { perform(tap) } }, open: open,
            sourceLine: sourceLine, tuneLine: tuneLine, error: row.error, notice: row.notice,
            retry: row.retry.flatMap { retry in row.retryName.map { Retry(name: $0) { onRetry(retry) } } },
            spokenState: row.lockedLabel, dimmed: row.isDimmed, isPinned: isPinned, isCurrent: isCurrent)
    }

    /// A linked recording's row. `perform` runs what a tap on the row does.
    public init(
        link row: LinkRowContent, keyTunings: MediaKeyTunings? = nil, isPinned: Bool = false,
        isCurrent: Bool = false, perform: @escaping (LinkRowContent.Tap) -> Void
    ) {
        self.init(
            glyph: row.glyph, title: row.title,
            secondLine: row.outboundURL.map { .link(row.outboundLabel, $0, name: row.outboundName) },
            keyTunings: keyTunings,
            actionLabel: row.actionLabel, action: row.tap.map { tap in { perform(tap) } }, notice: row.notice,
            dimmed: row.isDimmed, isPinned: isPinned, isCurrent: isCurrent)
    }
}

#if DEBUG
    #Preview("Media rows") {
        List {
            ForEach(SampleCatalog.recordingRows, id: \.self) { row in
                MediaRow(recording: row, open: {}, perform: { _ in }, onRetry: { _ in })
            }
            ForEach(SampleCatalog.linkRows, id: \.self) { row in
                MediaRow(link: row) { _ in }
            }
        }
    }
#endif
