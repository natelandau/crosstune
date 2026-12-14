import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// One tune as a document, in one readable column: the header with its key, title, property
/// buttons, and action buttons, then the content and the details.
struct TunePage: View {
    let model: TuneModel
    let detail: TuneDetail
    /// More's items the screen carries out, where More sits on the title's row.
    let more: TuneMoreHandlers?
    /// Opens the whole tune form on its lyrics field.
    let onAddLyrics: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var risen = false
    @State private var titleShows = true
    // periphery:ignore - read only as a $ binding
    @State private var addingScans: ScanAddChoice?
    /// The notice a copied link shows.
    @State private var notice: UndoBannerItem?

    /// Whether the page replaces the new-tune draft its tune was made on.
    private let replacesDraft: Bool

    init(
        model: TuneModel, detail: TuneDetail, replacesDraft: Bool = false, more: TuneMoreHandlers? = nil,
        onAddLyrics: @escaping () -> Void
    ) {
        self.model = model
        self.detail = detail
        self.more = more
        self.onAddLyrics = onAddLyrics
        self.replacesDraft = replacesDraft
    }

    var body: some View {
        ScrollView {
            TunePageColumn(
                model: model, detail: detail, addingScans: $addingScans, more: more, onAddLyrics: onAddLyrics,
                // The title a draft became is already in its place.
                titleRise: risen || reduceMotion || replacesDraft ? 0 : PageStyle.titleRise,
                onTitleShows: { titleShows = $0 },
                onLinkCopied: { notice = UndoBannerItem(message: TunePageRowText.linkCopied) }
            )
        }
        #if os(iOS)
            // On the scroll view, so a scroll of the page closes an open row.
            .swipeGroup(.stack)
        #endif
        // The marketing captures find the page's controls inside it.
        .accessibilityIdentifier("tune-page")
        .pageBackground()
        .undoBanner($notice)
        .claimsUndoBanner(notice != nil)
        .onAppear {
            // TuneScreen cross-fades the pages; the new title lifts into place as it does.
            withAnimation(reduceMotion ? nil : Motion.state) { risen = true }
        }
        .barTitle(detail.tune.title, shown: !titleShows)
        .modifier(
            TunePresentations(model: model, addingScans: $addingScans))
    }
}

/// What decides which parts of a tune's page show: the tune, and the state of its scans.
struct TunePageContent {
    let detail: TuneDetail
    let scans: Int
    /// Whether the scans have read, so the page knows whether the tune has any.
    var scansLoaded = true
    var addingScans = false
}

/// A part of a tune's page under the header and action buttons, in page order.
enum TunePageSection: Hashable {
    /// Recordings while the tune has none: the start card, with no heading.
    case startCard
    case recordings
    case lyrics
    case scans
    /// The dashed buttons for the content the tune lacks, with no heading.
    case addButtons([TunePageAddButton])
    case notes
    case details
    case lists
    /// Lists while the tune is in none: a dashed button, with no heading.
    case addToList

    /// Where on the page the part sits. A part that gives way to another in its place, such as
    /// the start card to Recordings, keeps its place, so the change animates there.
    enum Place: Hashable {
        case recordings, lyrics, scans, addButtons, notes, details, lists
    }

    var place: Place {
        switch self {
        case .startCard, .recordings: .recordings
        case .lyrics: .lyrics
        case .scans: .scans
        case .addButtons: .addButtons
        case .notes: .notes
        case .details: .details
        case .lists, .addToList: .lists
        }
    }
}

/// A dashed button for content a tune lacks.
enum TunePageAddButton: Hashable {
    case lyrics, scan
}

/// The page's header and column, laid out at full height so a snapshot can draw it without the
/// scroll view.
struct TunePageColumn: View {
    let model: TuneModel
    let detail: TuneDetail
    @Binding var addingScans: ScanAddChoice?
    /// More's items the screen carries out; nil leaves More off the title's row.
    var more: TuneMoreHandlers?
    /// Opens the whole tune form on its lyrics field, where lyrics are written and edited.
    var onAddLyrics: () -> Void = {}
    /// How far below its place the header sits, for the page's arrival.
    var titleRise: CGFloat = 0
    /// Hears whether the title is on screen as the page scrolls.
    var onTitleShows: (Bool) -> Void = { _ in }
    /// Hears that a row's Copy Link put its address on the pasteboard.
    var onLinkCopied: () -> Void = {}

    @Environment(\.tuneScreenActions) private var actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var recordingActionsTip = TipPresence.hidden
    /// Whether the tune's scans had read at the last render, so the parts their first read
    /// settles show at once rather than grow in after the page opens.
    @State private var scansSettled = false
    /// Whether the content is wide enough for the parts' wide layout, from its measured width.
    @State private var isWide = false

    /// The parts the page shows, in order. A part with no content is left out, or shows as a
    /// dashed add button with no heading. Add Scan waits until the scans have read and none is
    /// being added, so it never offers a scan the tune may already hold.
    nonisolated static func sections(for content: TunePageContent) -> [TunePageSection] {
        let detail = content.detail
        var sections: [TunePageSection] = [startsWithCard(detail) ? .startCard : .recordings]
        if detail.hasLyrics { sections.append(.lyrics) }
        if content.scans > 0 { sections.append(.scans) }
        let missing: [TunePageAddButton] =
            (detail.hasLyrics ? [] : [.lyrics])
            + (content.scansLoaded && content.scans == 0 && !content.addingScans ? [.scan] : [])
        if !missing.isEmpty { sections.append(.addButtons(missing)) }
        sections.append(.notes)
        sections.append(.details)
        sections.append(detail.lists.isEmpty ? .addToList : .lists)
        return sections
    }

    /// The lyrics' lines the tile shows, in order, without the blank lines between verses.
    nonisolated static func lyricsPreview(_ detail: TuneDetail) -> [String] {
        LyricLines.lines(detail.tune.lyrics).flatMap { $0 }
    }

    /// Whether Recordings opens on the start card, which is then the one way to add.
    nonisolated static func startsWithCard(_ detail: TuneDetail) -> Bool {
        detail.recordings.isEmpty && detail.links.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TuneHeader(model: model, detail: detail, more: more, onTitleShows: onTitleShows)
                .offset(y: titleRise)
                .tuneHeaderPlacement()
            content
                .padding([.horizontal, .bottom], PageStyle.pageMargin)
                .frame(maxWidth: Self.columnMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .font(PageStyle.body)
        // The whole column, header included, so a part the header gains in the same change,
        // such as Play with the first link, moves with the parts below it.
        .animation(Self.sectionAnimation(scansSettled: scansSettled, reduceMotion: reduceMotion), value: sections)
        .onChange(of: model.scans.isLoaded, initial: true) { scansSettled = model.scans.isLoaded }
    }

    /// The parts the page shows now, in order.
    private var sections: [TunePageSection] {
        let scans = model.scans
        return Self.sections(
            for: TunePageContent(
                detail: detail, scans: scans.layout.scanCount, scansLoaded: scans.isLoaded,
                addingScans: scans.isAdding))
    }

    /// The column's width with its margins: the readable page width. A wider window adds margin.
    fileprivate static var columnMaxWidth: CGFloat { PageStyle.pageMaxWidth + 2 * PageStyle.pageMargin }

    /// Whether parts laid out in `contentWidth` take their wide layout: Details as a grid, and
    /// more of the lyrics in their tile. The column's width decides, never the size class, which
    /// stays regular in a narrow iPad split column.
    nonisolated static func isWide(contentWidth: CGFloat) -> Bool {
        contentWidth >= PageStyle.tunePageWideMinWidth
    }

    private var addToList: (() -> Void)? {
        actions.addToList.map { add in { add(detail.userTune.id) } }
    }

    private var content: some View {
        let scans = model.scans
        let sections = sections
        return VStack(alignment: .leading, spacing: PageStyle.sectionGap) {
            // Without a list picker, Add to List has nothing to open and takes no place.
            ForEach(sections.filter { $0 != .addToList || addToList != nil }, id: \.place) { section in
                // One place for the part that fills it, so a part that gives way to another,
                // such as the start card to Recordings, cross-fades in place.
                ZStack(alignment: .topLeading) {
                    switch section {
                    case .startCard: startCard.transition(CrossFadeInPlace())
                    case .recordings: recordings.transition(CrossFadeInPlace())
                    case .lyrics: lyrics
                    case .scans: scansSection
                    case .addButtons(let buttons): addButtons(buttons)
                    case .notes: notes
                    case .details: TuneDetails(model: model, detail: detail, isWide: isWide)
                    case .lists: lists
                    case .addToList: addToListButton
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(Self.sectionArrival)
            }
            // A first add that failed leaves no Scans and Images section to say so.
            if !sections.contains(.scans), let failure = scans.failure {
                FailureText(failure)
            }
            AddedOn(date: detail.tune.createdAt.date, endsPage: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Reduced to the layout it picks, so a resize redraws the page only at the breakpoint.
        .onGeometryChange(for: Bool.self) { proxy in
            Self.isWide(contentWidth: proxy.size.width)
        } action: { wide in
            isWide = wide
        }
    }

    /// How a change of the page's parts moves: not at all until the scans' first read has
    /// settled which parts show, since nothing loads in with motion, and not under Reduce
    /// Motion.
    nonisolated static func sectionAnimation(scansSettled: Bool, reduceMotion: Bool) -> Animation? {
        guard scansSettled else { return nil }
        return Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion)
    }

    /// A part that arrives, such as Lyrics once the tune has words, grows open from its top
    /// edge, moving the parts below down with it.
    private static var sectionArrival: AnyTransition {
        #if os(iOS)
            .topEdgeCollapse
        #else
            .opacity
        #endif
    }

    /// The start card stands alone, with no heading.
    private var startCard: some View {
        VStack(alignment: .leading, spacing: Self.mediaRowGap) {
            FirstRecordingCard(model: model, detail: detail)
            mediaFailure
        }
    }

    private var recordings: some View {
        PageSection(TuneScreen.recordingsHeader) {
            TuneMediaAddMenu(model: model, detail: detail)
        } content: {
            VStack(alignment: .leading, spacing: Self.mediaRowGap) {
                #if os(iOS)
                    TuneMediaRows(
                        model: model, detail: detail, showsTip: recordingActionsTip.isShown,
                        onLinkCopied: onLinkCopied)
                #else
                    TuneMediaRows(model: model, detail: detail, onLinkCopied: onLinkCopied)
                        .environment(\.mediaNoticeInHeading, true)
                #endif
                mediaFailure
            }
            .claimsTip(RecordingActionsTip(), presence: $recordingActionsTip)
        }
    }

    @ViewBuilder private var mediaFailure: some View {
        if let failure = model.failure(at: .media) {
            FailureText(failure)
        }
    }

    #if os(macOS)
        static let mediaRowGap: CGFloat = 8
    #else
        static let mediaRowGap: CGFloat = 10
    #endif

    private var readLyrics: (() -> Void)? {
        actions.readLyrics.map { read in { read(detail.tune.id) } }
    }

    /// The lyrics' first lines in an outlined tile. The tile and the heading's chevron open the
    /// reader.
    private var lyrics: some View {
        PageSection(TuneFieldLabels.lyrics, onOpen: readLyrics) {
            Button {
                readLyrics?()
            } label: {
                LyricsTile(lines: Self.lyricsPreview(detail), lineLimit: Self.lyricsTileLines(wide: isWide))
            }
            .buttonStyle(.labelOnly)
            .disabled(readLyrics == nil)
            .lyricsZoomSource(tuneID: detail.tune.id)
            .accessibilityLabel(TuneScreen.openLyrics)
        }
    }

    /// A wider page shows more of the lyrics in the tile.
    private static func lyricsTileLines(wide: Bool) -> Int {
        wide ? 6 : 4
    }

    private var scansSection: some View {
        let scans = model.scans
        let layout = scans.layout
        return PageSection(TuneScreen.scansHeader) {
            ScanHeaderControls(model: scans, adding: $addingScans)
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                ScanStrip(model: scans, tuneID: detail.tune.id)
                if let failure = scans.failure {
                    FailureText(failure)
                } else if let note = layout.limitNote {
                    Text(note)
                        .font(PageStyle.secondary)
                        .foregroundStyle(.textSecondary)
                }
            }
        }
    }

    private var notes: some View {
        PageSection(TuneScreen.notesHeader) {
            NotesField(model: model, stored: detail.userTune.notes)
        }
    }

    /// The lists the tune is in, each opening its list, then Add to List.
    private var lists: some View {
        PageSection(AttributeCopy.listsGroup) {
            TuneListButtons(model: model, detail: detail, onAddToList: addToList)
        }
    }

    private var addToListButton: some View {
        TuneListButtons(model: model, detail: detail, onAddToList: addToList)
    }

    /// Dashed Add Lyrics and Add Scan, side by side when both show and room allows.
    private func addButtons(_ buttons: [TunePageAddButton]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PageStyle.headingGap) { addButtonViews(buttons) }
            VStack(spacing: PageStyle.headingGap) { addButtonViews(buttons) }
        }
    }

    private func addButtonViews(_ buttons: [TunePageAddButton]) -> some View {
        ForEach(buttons, id: \.self) { button in
            switch button {
            case .lyrics:
                Button(action: onAddLyrics) {
                    DashedAddButtonLabel(title: TuneScreen.addLyrics)
                }
                .labelMenuAppearance(ring: .surface)
            case .scan:
                ScanAddMenu(isEnabled: true, choice: $addingScans) {
                    DashedAddButtonLabel(title: TuneScreen.addScan)
                }
                .labelMenuAppearance(ring: .surface)
            }
        }
    }
}

/// A cross-fade between two parts in one place. The part leaving closes from its bottom edge
/// as it fades, so the place moves to the arriving part's height with the fade, rather than
/// holding the taller one until the fade ends.
private struct CrossFadeInPlace: Transition {
    private static let unclipped: CGFloat = 1000

    func body(content: Content, phase: TransitionPhase) -> some View {
        ShareOfHeight(share: phase == .didDisappear ? 0 : 1) {
            content.opacity(phase.isIdentity ? 1 : 0)
        }
        // Clips only while it closes, so a part at rest keeps its rings and shadows.
        .mask { Rectangle().padding(phase == .didDisappear ? 0 : -Self.unclipped) }
    }
}

/// Lays its one view out at its own height times `share`, from the top. The share animates, so
/// the space the view takes grows or closes with the animation.
@Animatable
private struct ShareOfHeight: Layout {
    var share: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: size.width, height: size.height * share)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// The first lines of a tune's lyrics in an outlined tile with no fill, wrapping at large text.
private struct LyricsTile: View {
    let lines: [String]
    let lineLimit: Int

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PageStyle.surfaceRadius)
        Text(lines.joined(separator: "\n"))
            .contentMask()
            .foregroundStyle(.textPrimary)
            .lineLimit(lineLimit)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(PageStyle.attributesCardInset)
            .overlay { shape.strokeBorder(Palette.borderStrong, lineWidth: 1) }
            .contentShape(shape)
    }
}

extension View {
    /// Places the header at the top of the page, within the page's margins and the column's
    /// readable width. The new-tune draft places its header the same way.
    func tuneHeaderPlacement() -> some View {
        padding(.horizontal, PageStyle.pageMargin)
            #if !os(macOS)
                .padding(.top, PageStyle.pageMargin)
            #endif
            .padding(.bottom, PageStyle.sectionGap)
            .frame(maxWidth: TunePageColumn.columnMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}
