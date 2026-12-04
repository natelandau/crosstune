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
    private let titleIsAppText: Bool
    private let secondLine: SecondLine?
    /// Whether a text second line wraps rather than holding to one line.
    private let secondLineWraps: Bool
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
    /// How far a row that cannot act fades.
    private static let dimmedOpacity = 0.6
    private let isDimmed: Bool

    private let metrics = RowSlotMetrics()
    @Environment(\.spacing) private var spacing
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    @Environment(\.mediaNoticeInHeading) private var noticeInHeading

    /// `titleIsAppText` marks a title the app worded, such as a date, which is never cut at the
    /// accessibility text sizes. `actionLabel` names what the row does or would do, "Play" or
    /// "Downloading"; with no `action` the row is inert. `open`, when set, is the row's own press,
    /// and `action` moves to the glyph in the action slot. `dimmed` marks a row whose control
    /// cannot act right now, such as a download offline.
    public init(
        glyph: MediaGlyph, title: String, titleIsAppText: Bool = false, secondLine: SecondLine?,
        secondLineWraps: Bool = false, actionLabel: String? = nil, action: (() -> Void)? = nil,
        open: (() -> Void)? = nil,
        sourceLine: SourceLine? = nil, tuneLine: TuneLine? = nil, error: String? = nil, notice: String? = nil,
        retry: Retry? = nil, spokenState: String? = nil, dimmed: Bool = false
    ) {
        self.glyph = glyph
        self.title = title
        self.titleIsAppText = titleIsAppText
        self.secondLine = secondLine
        self.secondLineWraps = secondLineWraps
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
    }

    /// The row control's spoken name: the actionLabel and the lines it shows, a comma between
    /// lines.
    nonisolated public static func accessibilityName(actionLabel: String?, title: String, details: [String]) -> String {
        let first = actionLabel.map { "\($0) \(title)" } ?? title
        return ([first] + details).joined(separator: ", ")
    }

    public var body: some View {
        HStack(alignment: .center, spacing: spacing(4)) {
            VStack(alignment: .leading, spacing: spacing.rowLineGap) {
                Text(title)
                    .contentMask()
                    .font(Self.titleFont)
                    .rowLineLimit(titleIsAppText ? .app : .person)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                if case .text(let meta) = secondLine {
                    Text(meta)
                        .font(Self.lineFont)
                        .monospacedDigit()
                        .foregroundStyle(.textSecondary)
                        .modifier(SecondLineLimit(wraps: secondLineWraps))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                ForEach(lineControls) { control in
                    innerControl(control)
                }
                if let notice, !noticeInHeading {
                    Text(notice)
                        .font(Self.smallFont)
                        .foregroundStyle(.textSecondary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                if let error {
                    Text(error)
                        .font(Self.smallFont)
                        .foregroundStyle(Palette.danger)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                if let retry, dynamicTypeSize.isAccessibilitySize {
                    // Beside the text it would leave a column too narrow for whole words.
                    retryButton(retry)
                        .textButtonAlignedToLeadingEdge()
                }
            }
            Spacer(minLength: 0)
            if let retry {
                // Retry stands where the glyph would, so a stuck row's text ends on the same
                // edge as its neighbors' and the slot never holds two controls.
                if !dynamicTypeSize.isAccessibilitySize { retryButton(retry) }
            } else if open != nil {
                slotControl
                    .environment(\.rowGlyphBase, PageStyle.mediaRowGlyphSize)
            } else {
                glyphSlot
                    .environment(\.rowGlyphBase, PageStyle.mediaRowGlyphSize)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        #if os(macOS)
            .frame(minHeight: MacStyle.mediaRowMinHeight)
        #endif
        .opacity(isDimmed ? Self.dimmedOpacity : 1)
        // The whole row answers a tap, under the link out and Retry, which keep their own.
        .background { rowControl }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var rowControl: some View {
        // A row that opens a page presses to open it, and its slot keeps the action.
        if let press = open ?? action {
            Button(action: press) { Color.clear.contentShape(.rect) }
                .buttonStyle(.labelOnly)
                .accessibilityLabel(rowName)
        } else {
            Color.clear
                .accessibilityElement()
                .accessibilityLabel(rowName)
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

    /// Whether the lines under the meta stack as full 44 point rows. One line's target reaches
    /// into the space around it without growing the row; two padded that way would overlap,
    /// and the later one would take the earlier one's taps.
    var stacksLineControls: Bool { lineControls.count > 1 }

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
            HStack(spacing: 4) {
                Text(text)
                Image(systemName: "arrow.up.right")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            .font(Self.lineFont)
            #if os(macOS)
                .macHoverAccent()
            #endif
            .lineTarget(stacked: stacksLineControls, reach: 12)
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
            HStack(spacing: 4) {
                Text(line.title)
                    .contentMask()
                    .rowLineLimit(.app)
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
            .lineTarget(stacked: stacksLineControls, reach: 14)
        }
        .buttonStyle(.rowLine)
        .accessibilityLabel(line.name)
    }

    /// Its own control over the row's, so a tap on the tune's name opens the tune rather than
    /// playing. Only as wide as its text, leaving the rest of the line to the row.
    private func tuneLineButton(_ line: TuneLine) -> some View {
        Button(action: line.action) {
            HStack(spacing: 4) {
                Text(line.title)
                    .contentMask()
                    .lineLimit(1)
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
            .lineTarget(stacked: stacksLineControls, reach: 14)
        }
        .buttonStyle(.rowLine)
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
        if case .text(let meta) = secondLine { details.append(meta) }
        if let notice { details.append(notice) }
        if let error { details.append(error) }
        if let spokenState { details.append(spokenState) }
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
        private static let titleFont = MacStyle.body
        private static let lineFont = MacStyle.secondary
        private static let smallFont = MacStyle.secondary
    #else
        private static let titleFont = Font.body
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
        RowDownloadGlyph(
            isDownloading: glyph == .downloading, readySymbol: glyph == .play ? glyph.systemName : nil,
            ringLabel: slotName ?? ""
        ) {
            if slotIsControl, let action {
                let name = slotName ?? title
                RowActionSlot {
                    RowSlotButton(action: action) { symbol.foregroundStyle(.textPrimary) }
                        .accessibilityLabel(name)
                        #if os(macOS)
                            .help(name)
                        #endif
                }
            } else {
                settledGlyphSlot
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(slotName ?? "")
            }
        }
        .allowsHitTesting(slotIsControl)
        .accessibilityHidden(!slotIsControl && slotName == nil)
    }

    @ViewBuilder private var symbol: some View {
        if let name = glyph.systemName { RowGlyphImage(systemName: name) }
    }
}

extension EnvironmentValues {
    /// True where a section says its rows' notice once, so each row only speaks it.
    @Entry var mediaNoticeInHeading = false
}

extension View {
    /// A 44 point hit area for a line inside a row. Alone, it reaches `reach` past the text into
    /// the space around it without growing the row; stacked, each line takes a full 44 points.
    fileprivate func lineTarget(stacked: Bool, reach: CGFloat) -> some View {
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

/// A row's second line: one line, or every line it needs where its words must never be cut.
private struct SecondLineLimit: ViewModifier {
    let wraps: Bool

    func body(content: Content) -> some View {
        if wraps {
            content.fixedSize(horizontal: false, vertical: true)
        } else {
            content.rowLineLimit(.app)
        }
    }
}

extension MediaRow {
    /// A recording's row. `sourceLine` names the site an import came from; `tuneLine` names a
    /// filed recording's tune when no heading above does. `open` runs a press on the row, which
    /// opens the recording's page; `perform` runs what a press on the action slot does; `onRetry`
    /// runs Retry.
    public init(
        recording row: RecordingRowContent, sourceLine: SourceLine? = nil, tuneLine: TuneLine? = nil,
        open: @escaping () -> Void, perform: @escaping (RecordingRowContent.Tap) -> Void,
        onRetry: @escaping (RecordingText.Retry) -> Void
    ) {
        self.init(
            glyph: row.glyph, title: row.title, titleIsAppText: row.titleIsDate, secondLine: .text(row.meta),
            secondLineWraps: row.metaWraps, actionLabel: row.actionLabel,
            action: row.tap.map { tap in { perform(tap) } }, open: open,
            sourceLine: sourceLine, tuneLine: tuneLine, error: row.error, notice: row.notice,
            retry: row.retry.flatMap { retry in row.retryName.map { Retry(name: $0) { onRetry(retry) } } },
            spokenState: row.lockedLabel, dimmed: row.isDimmed)
    }

    /// A linked recording's row. `perform` runs what a tap on the row does.
    public init(link row: LinkRowContent, perform: @escaping (LinkRowContent.Tap) -> Void) {
        self.init(
            glyph: row.glyph, title: row.title,
            secondLine: row.outboundURL.map { .link(row.outboundLabel, $0, name: row.outboundName) },
            actionLabel: row.actionLabel, action: row.tap.map { tap in { perform(tap) } }, notice: row.notice,
            dimmed: row.isDimmed)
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
