import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import SwiftUI

/// A group's title over its recordings, as a plain heading with no card behind it.
struct RecordingsGroupHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(PageStyle.sectionHeading)
            #if os(macOS)
                .foregroundStyle(Palette.textPrimary)
            #else
                .foregroundStyle(.textPrimary)
            #endif
            .textCase(nil)
            .padding(.top, PageStyle.groupHeadingTop)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A group of rows under its heading. On the Mac the heading is a row of its own, so the space
/// above it is the list's row spacing and not the wider gap the system sets between sections.
struct RecordingsGroup<Rows: View, Header: View>: View {
    @ViewBuilder let rows: Rows
    @ViewBuilder let header: Header

    @Environment(\.groupHeadingsScroll) private var headingsScroll

    var body: some View {
        #if os(macOS)
            header
                .listRowInsets(MacStyle.columnRowInsets(top: 12, bottom: 2))
                .plainListRow()
            rows
        #else
            if headingsScroll {
                Section {
                    header
                        .plainListRow()
                        .selectionDisabled()
                    rows
                }
            } else {
                Section {
                    rows
                } header: {
                    header.fadesWhenPushed()
                }
            }
        #endif
    }
}

extension EnvironmentValues {
    /// Whether a group's heading scrolls away with its rows instead of staying at the list's top,
    /// for a list with little height.
    @Entry var groupHeadingsScroll = false
}

/// The recordings of an arrangement as sections of a list: the unfiled ones, then the filed ones.
/// Every list of the musician's recordings shows them through this, so a recording reads and acts
/// the same in each.
struct RecordingRows: View {
    /// One of the arrangement's two sections.
    enum Part {
        case unfiled, filed
    }

    let model: RecordingsModel
    let arrangement: RecordingArrangement
    /// The sections to show, top to bottom. One with no recordings is left out.
    var parts: [Part] = [.unfiled, .filed]
    /// The count and sort, on the first section's header. Nil where they show elsewhere.
    var listHeader: ListHeader<RecordingSort>?
    /// The screen the rows are on, which their plays and page opens are reported as started from.
    let source: ActionSource
    let sort: RecordingSort
    /// Whether a row offers to start a selection.
    var offersSelect = true
    @Binding var selection: TuneSelection
    let focusedRow: AccessibilityFocusState<String?>.Binding
    /// Where a line that names a tune marks its zoom source.
    let zoom: Namespace.ID
    /// Opens a tune, zooming from its line where `zoom` is not nil.
    let openTune: (_ tuneID: String, _ zoom: Namespace.ID?) -> Void

    @State private var deleting: RecordingView?
    @Environment(PlayerModel.self) private var player: PlayerModel?
    @Environment(RecordingTransferActions.self) private var transfers: RecordingTransferActions?
    @Environment(\.detailRecording) private var detailRecording
    @Environment(\.plan) private var plan
    #if os(macOS)
        @Environment(RecorderHost.self) private var recorders: RecorderHost?
        @Environment(\.openRecordingPage) private var openRecordingPage
        @Environment(\.premium) private var premium
    #endif

    /// The space above and below a media row on the Mac, which sits at the column's tune row edges.
    static let macRowInset: CGFloat = 4

    var body: some View {
        ForEach(parts, id: \.self) { part in
            switch part {
            case .unfiled: unfiledSection
            case .filed: filedSection
            }
        }
    }

    @ViewBuilder private var unfiledSection: some View {
        if !arrangement.unfiled.isEmpty {
            RecordingsGroup {
                ForEach(arrangement.unfiled) { view in
                    row(view)
                }
            } header: {
                sectionHeader(RecordingsListText.unfiled, listHeader: listHeader, rows: arrangement.unfiled)
            }
        }
    }

    /// The filed recordings in one section: flat, each row naming its tune, or under a line per
    /// tune.
    @ViewBuilder private var filedSection: some View {
        let listHeader = arrangement.unfiled.isEmpty ? listHeader : nil
        switch arrangement.filed {
        case .flat(let views):
            if !views.isEmpty {
                RecordingsGroup {
                    ForEach(views) { view in
                        row(view, opensTune: true)
                    }
                } header: {
                    sectionHeader(RecordingsListText.filed, listHeader: listHeader, rows: views)
                }
            }
        case .byTune(let tunes):
            if !tunes.isEmpty {
                RecordingsGroup {
                    ForEach(tunes) { tune in
                        tuneLabel(tune)
                        ForEach(tune.views) { view in
                            row(view)
                        }
                    }
                } header: {
                    sectionHeader(RecordingsListText.filed, listHeader: listHeader, rows: tunes.flatMap(\.views))
                }
            }
        }
    }

    /// A section's title, under the list header when the section leads the recordings. A row of
    /// its own between two sections would sit apart from both, so the count and sort ride on
    /// the first section's header, directly above the rows they describe.
    @ViewBuilder private func sectionHeader(
        _ title: String, listHeader: ListHeader<RecordingSort>?, rows: [RecordingView]
    ) -> some View {
        if let listHeader {
            VStack(alignment: .leading, spacing: 0) {
                listHeader
                    .textCase(nil)
                RecordingsGroupHeading(title: title)
            }
            .headerInsets()
        } else {
            heading(title, rows: rows)
        }
    }

    /// A group's heading; on the Mac it says Stop recording to play once for `rows`, when one of
    /// them would.
    private func heading(_ title: String, rows: [RecordingView]) -> some View {
        #if os(macOS)
            VStack(alignment: .leading, spacing: 2) {
                RecordingsGroupHeading(title: title)
                if blocksPlay(rows) {
                    Text(MediaText.stopRecordingToPlay)
                        .font(MacStyle.secondary)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .headerInsets()
        #else
            RecordingsGroupHeading(title: title)
                .headerInsets()
        #endif
    }

    #if os(macOS)
        /// Whether a recording under way disables one of `rows`' plays.
        private func blocksPlay(_ rows: [RecordingView]) -> Bool {
            guard recorders?.isCapturing == true else { return false }
            return rows.contains { view in
                RecordingRowContent.blocksPlay(
                    view.recording, file: view.file, loaded: player?.holds(.recording, id: view.id) ?? false,
                    downloading: transfers?.isDownloading(view.id) ?? false)
            }
        }
    #endif

    /// A recording's row. A filed one names its tune in a tune line when `opensTune`, and
    /// otherwise sits under a line naming it; either way its title never falls back to the tune.
    private func row(_ view: RecordingView, opensTune: Bool = false) -> some View {
        let isSelected = TuneSelection.rowIsSelected(view.id, selection: selection, detailTune: detailRecording)
        let rowItem = item(view, opensTune: opensTune)
        return
            rowItem
            .newRecordingHighlight(view.id)
            #if os(macOS)
                // The space above and below the row is inside the row's open button rather than in
                // the list's row insets, so a click anywhere on the row but its slot opens the page,
                // and the list's selection never has to.
                .padding(.vertical, Self.macRowInset)
                .selectionRow(
                    $selection, row: view.id,
                    title: RecordingText.title(
                        view.recording, tuneTitle: view.tuneTitle, tuneNamedAbove: view.tuneID != nil)
                )
                .background {
                    if !selection.isActive {
                        Button {
                            rowItem.openPage(openRecordingPage, player: player, premium: premium)
                        } label: {
                            Color.clear.contentShape(.rect)
                        }
                        .buttonStyle(.labelOnly)
                        .accessibilityHidden(true)
                        // The row's own button takes the same press, so keyboard focus stops there alone.
                        .leavesFocusOnPress()
                    }
                }
                .listItemRow()
            #else
                .listItemRow(macVerticalInset: Self.macRowInset)
            #endif
            .unselectedRowBackground(isSelected: isSelected)
            #if os(macOS)
                .macRowSelected(isSelected)
            #endif
            .accessibilityFocused(focusedRow, equals: view.id)
            .tag(view.id)
            .recordingRowActions(
                id: view.id, onDelete: { deleting = view },
                deleteDisabledReason: RecordingScreenText.deleteDisabledReason(view),
                isSelecting: selection.isActive, onSelect: offersSelect ? { selection.enter(with: view.id) } : nil
            )
            .confirmsRecordingDelete($deleting.matching(view.id), delete: delete)
    }

    /// The row itself, whose open the Mac inset around it shares, so both presses gate alike.
    private func item(_ view: RecordingView, opensTune: Bool) -> RecordingItem {
        let open = view.tuneID.map { tuneID in { openTune(tuneID, nil) } }
        return RecordingItem(
            view: view, source: source, tuneNamedAbove: view.tuneID != nil,
            storage: model.storage(plan: plan?.plan ?? .unknown), uploadLimits: model.uploadLimits, sort: sort,
            onOpenTune: opensTune ? open : nil, isSelecting: selection.isActive
        ) { kind in
            retry(view.id, kind)
        }
    }

    /// The line over one tune's recordings under Tune sort. The whole line opens the tune.
    private func tuneLabel(_ tune: TuneRecordings) -> some View {
        Button {
            openTune(tune.tuneID, zoom)
        } label: {
            HStack(spacing: 4) {
                Text(tune.tuneTitle)
                    .contentMask()
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .font(PageStyle.groupLabel)
            .foregroundStyle(.textSecondary)
            .frame(minHeight: PageStyle.lineButtonHeight)
            .contentShape(.rect)
        }
        .buttonStyle(.labelOnly)
        // Leaving for the tune would end the selection.
        .disabled(selection.isActive)
        .matchedTransitionSource(id: tune.tuneID, in: zoom)
        .accessibilityAddTraits(.isHeader)
        .selectionDisabled()
        #if os(macOS)
            .listItemRow(macVerticalInset: Self.macRowInset)
        #endif
    }

    private func retry(_ recordingID: String, _ kind: RecordingText.Retry) {
        guard let transfers else { return }
        Task {
            do {
                try await transfers.retry(recordingID, kind)
            } catch {
                model.report(error)
            }
        }
    }

    private func delete(_ view: RecordingView) {
        // The player lets go of the audio before its file goes.
        if player?.holds(.recording, id: view.id) == true { player?.close() }
        Task { await model.delete(view.id) }
    }
}

extension View {
    /// A section header's place: on the Mac where the inset list puts it; on iOS with no top
    /// padding, since the space between sections already sets the groups apart.
    func headerInsets() -> some View {
        #if os(macOS)
            self
        #else
            listRowInsets(EdgeInsets(top: 0, leading: Spacing.rowSideInset, bottom: 4, trailing: Spacing.rowSideInset))
        #endif
    }
}
