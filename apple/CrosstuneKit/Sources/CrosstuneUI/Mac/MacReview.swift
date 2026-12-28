#if os(macOS)
    import CrosstuneCommands
    import CrosstuneDesign
    import SwiftUI

    /// The Mac's review of an import: the questions, and a table of the tunes whose values change in
    /// place. The questions stand beside the table where the sheet has the room, else over it.
    struct MacReview: View {
        let review: ReviewSession
        let model: ImportModel

        @State private var placement = TableColumnsPlacement()
        @State private var tuneRows = TuneRowAnchors()

        var body: some View {
            ScrollViewReader { proxy in
                MacFormScroll {
                    QuestionsAndTunesLayout(hasQuestions: review.hasQuestions, spacing: MacForm.sectionGap) {
                        questions
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .contain)
                            // Add waits for them, so a screen reader comes to them first.
                            .accessibilitySortPriority(1)
                            .onGeometryChange(for: CGSize.self, of: \.size) { before, size in
                                // A new width is a new size of the sheet, not a change of the review.
                                guard before.width == size.width, let held = tuneRows.held else { return }
                                proxy.scrollTo(held.id, anchor: held.anchor)
                            }
                        tunes
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .contain)
                }
            }
            .onScrollTargetVisibilityChange(idType: String.self) { tuneRows.inView = $0 }
            .modifier(ResumesTypingAfterHiding())
            .onChange(of: review.id, initial: true) {
                review.onWillChange = { [tuneRows] isAnswer in tuneRows.reviewWillChange(isAnswer: isAnswer) }
            }
        }

        private var questions: some View {
            VStack(alignment: .leading, spacing: MacForm.sectionGap) {
                SameNameQuestions(review: review)
                TuningQuestion(review: review)
            }
            // An answer must reach the review that shows, also when its question looks the same.
            .id(review.id)
        }

        private var tunes: some View {
            let table = ReviewTable(model, review: review, placement: placement)
            return VStack(alignment: .leading, spacing: MacForm.sectionGap) {
                ReviewNotes(review: review, waitsForTitles: table?.hasTitle == false)
                if let table {
                    MacFormSection(
                        review.rows.isEmpty ? nil : ImportCopy.tunesFound(review.rows.count),
                        subtitle: table.hasTitle ? ImportCopy.checkTheColumns : ImportCopy.chooseTitleColumn,
                        card: false
                    ) {
                        VStack(alignment: .leading, spacing: MacForm.headingGap) {
                            MacFormSection { ColumnNotes(columns: table.columns, model: model) }
                            if table.hasTitle {
                                tuneRows(table)
                            } else {
                                plainRows(table)
                            }
                        }
                    }
                } else if !review.rows.isEmpty {
                    MacFormSection(
                        ImportCopy.tunesFound(review.rows.count), subtitle: ImportCopy.clickToChange, card: false
                    ) {
                        tuneRows(nil)
                    }
                }
            }
        }

        private func tuneRows(_ table: ReviewTable?) -> some View {
            MacLazyCard(review.rows, dividesHeading: table != nil) { row in
                MacFoundTuneRow(
                    shown: review.shownTune(row), cells: table?.cells(of: row), review: review, placement: placement
                )
                .equatable()
                // Another review can hold another tune under the key of a row that is open.
                .id(review.id)
            } heading: {
                MacFoundTuneHeading(table: table, model: model)
            } onMove: { row, anchor in
                tuneRows.anchors[row] = anchor
            }
        }

        private func plainRows(_ table: ReviewTable) -> some View {
            MacLazyCard(table.plainRows, dividesHeading: true) { row in
                MacTableLine {
                    HiddenCheckbox()
                } cells: {
                    PlainTableCells(row: row, table: table)
                } end: {
                    HiddenMoreButton()
                }
            } heading: {
                MacFoundTuneHeading(table: table, model: model)
            }
        }
    }

    /// Where the rows of the tunes are on the page, so a question that comes or goes over them leaves
    /// them there. A row and not an offset, since a lazy stack only guesses the heights over a row.
    @MainActor
    private final class TuneRowAnchors {
        /// How far down the page each row is, from 0 at the top to 1 at the end, by its key.
        var anchors: [String: CGFloat] = [:]
        /// The keys of the rows on the screen. A row that the stack hides keeps its last anchor.
        var inView: [String] = []
        /// The first row in view before the last change, or nil when the page stays where it is.
        private(set) var held: (id: String, anchor: UnitPoint)?

        /// Call it before the page shows a change of the review. The person who answers works in the
        /// questions, so an answer leaves the page where it is.
        func reviewWillChange(isAnswer: Bool) {
            held = nil
            guard !isAnswer else { return }
            let rows = inView.compactMap { row in anchors[row].map { (id: row, y: $0) } }
            held = rows.filter { 0...1 ~= $0.y }.min { $0.y < $1.y }.map { ($0.id, UnitPoint(x: 0, y: $0.y)) }
        }
    }

    /// Gives a field its insertion point back when a lazy stack hid it for one layout. The stack does
    /// that to a row that is out of view between a change of the content and the scroll after it, and
    /// AppKit ends the typing in a field that is hidden.
    private struct ResumesTypingAfterHiding: ViewModifier {
        private final class Typing {
            weak var field: NSTextField?
            var selection = NSRange()
        }

        @State private var typing = Typing()

        func body(content: Content) -> some View {
            content
                .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) {
                    // AppKit moves the insertion point to the start before it ends the typing.
                    guard let editor = $0.object as? NSTextView, let field = editor.delegate as? NSTextField,
                        !field.isHiddenOrHasHiddenAncestor
                    else { return }
                    typing.field = field
                    typing.selection = editor.selectedRange()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSControl.textDidEndEditingNotification)) {
                    guard let field = $0.object as? NSTextField, field === typing.field,
                        field.isHiddenOrHasHiddenAncestor
                    else { return }
                    let selection = typing.selection
                    // The run loop does this before it takes the next key, which a task may not.
                    RunLoop.main.perform {
                        MainActor.assumeIsolated { resume(field, at: selection) }
                    }
                }
        }

        private func resume(_ field: NSTextField, at selection: NSRange) {
            guard let window = field.window else { return }
            // Shows the row again, now that the page scrolled to it.
            window.contentView?.layoutSubtreeIfNeeded()
            guard !field.isHiddenOrHasHiddenAncestor, window.firstResponder === window,
                window.makeFirstResponder(field)
            else { return }
            field.currentEditor()?.selectedRange = selection
        }
    }

    /// Rows in the look of a form card, under a heading row. A form card draws all of its rows at
    /// once, which is slow for hundreds of tunes.
    struct MacLazyCard<Item: Identifiable, Row: View, Heading: View>: View {
        private let items: [Item]
        private let dividesHeading: Bool
        private let row: (Item) -> Row
        private let heading: Heading
        private let onMove: (Item.ID, CGFloat) -> Void

        /// `onMove` takes the anchor that a scroll to a row needs to leave the row where it is.
        init(
            _ items: [Item], dividesHeading: Bool = false, @ViewBuilder row: @escaping (Item) -> Row,
            @ViewBuilder heading: () -> Heading, onMove: @escaping (Item.ID, CGFloat) -> Void = { _, _ in }
        ) {
            self.items = items
            self.dividesHeading = dividesHeading
            self.row = row
            self.heading = heading()
            self.onMove = onMove
        }

        var body: some View {
            LazyVStack(alignment: .leading, spacing: 0) {
                heading
                    .padding(MacForm.rowPadding)
                ForEach(items) { item in
                    VStack(spacing: 0) {
                        if dividesHeading || item.id != items.first?.id {
                            Rectangle()
                                .fill(Palette.border)
                                .frame(height: 1)
                                .padding(.horizontal, MacForm.rowInset)
                        }
                        row(item)
                            .padding(MacForm.rowPadding)
                    }
                    .onGeometryChange(for: CGFloat?.self) { geometry in
                        geometry.bounds(of: .scrollView(axis: .vertical)).map { page in
                            -page.minY / (page.height - geometry.size.height)
                        }
                    } action: { anchor in
                        if let anchor { onMove(item.id, anchor) }
                    }
                }
            }
            .scrollTargetLayout()
            .padding(MacForm.cardPadding)
            .background(Palette.surface, in: .rect(cornerRadius: MacForm.cardRadius))
            .macSurfaceContainer()
        }
    }

    /// The widths that the headings and every row share when the tunes came from no table, so the
    /// columns line up. The title takes the rest.
    private enum MacFoundTuneColumns {
        static let targets: [ColumnTarget] = [.title, .key, .status]

        static func width(_ target: ColumnTarget) -> CGFloat? {
            switch target {
            case .key: 88
            case .status: 132
            default: nil
            }
        }
    }

    /// The parts of every row of the table: a check, the columns, and a button at the end, which do
    /// not scroll sideways with the columns.
    private struct MacTableLine<Check: View, Cells: View, End: View>: View {
        @ViewBuilder let check: Check
        @ViewBuilder let cells: Cells
        @ViewBuilder let end: End

        var body: some View {
            HStack(alignment: .top, spacing: ReviewLayout.columnGap) {
                check.frame(height: MacControl.regularHeight)
                cells.frame(maxWidth: .infinity, alignment: .leading)
                end
            }
        }
    }

    /// Holds the column of the checks in a row that has none.
    private struct HiddenCheckbox: View {
        var body: some View {
            Toggle(isOn: .constant(false)) { EmptyView() }
                .labelsHidden()
                .toggleStyle(.macCheckbox)
                .hidden()
        }
    }

    /// Holds the column of the arrows in a row that has none.
    private struct HiddenMoreButton: View {
        var body: some View {
            Button {
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.icon)
            .hidden()
        }
    }

    /// The names of the columns, with their menus when the tunes came from a table.
    private struct MacFoundTuneHeading: View {
        let table: ReviewTable?
        let model: ImportModel

        var body: some View {
            MacTableLine {
                HiddenCheckbox()
            } cells: {
                if let table {
                    ColumnHeadings(table: table, model: model)
                } else {
                    HStack(spacing: ReviewLayout.columnGap) {
                        ForEach(MacFoundTuneColumns.targets, id: \.self) { target in
                            let width = MacFoundTuneColumns.width(target)
                            Text(target.label)
                                .frame(width: width, alignment: .leading)
                                .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
                        }
                    }
                    .font(MacStyle.secondary)
                    .foregroundStyle(Palette.textSecondary)
                    // Each control of a row has its own name.
                    .accessibilityHidden(true)
                }
            } end: {
                HiddenMoreButton()
            }
        }
    }

    /// One tune of the table. Its arrow opens the fields that the table has no column for.
    private struct MacFoundTuneRow: View, Equatable {
        let shown: ShownTune
        /// Nil when the tune came from no table.
        let cells: TableTuneCells?
        let review: ReviewSession
        let placement: TableColumnsPlacement

        @State private var isOpen = false
        @FocusState private var genreFocused: Bool

        nonisolated static func == (before: Self, after: Self) -> Bool {
            before.shown == after.shown && before.cells == after.cells && before.review === after.review
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                MacTableLine {
                    IncludedCheck(shown: shown, review: review)
                } cells: {
                    if let cells {
                        TableTuneRow(cells: cells, shown: shown, review: review, placement: placement)
                    } else {
                        HStack(spacing: ReviewLayout.columnGap) {
                            ForEach(MacFoundTuneColumns.targets, id: \.self) { target in
                                FoundTuneCell(
                                    target: target, columnName: target.label, written: "", shown: shown,
                                    review: review, width: MacFoundTuneColumns.width(target))
                            }
                        }
                    }
                } end: {
                    Button {
                        isOpen.toggle()
                    } label: {
                        Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    }
                    .buttonStyle(.icon)
                    .accessibilityLabel(ImportCopy.moreDetails(of: shown.name))
                    .accessibilityAddTraits(isOpen ? .isSelected : [])
                    .contentMask()
                }
                let details = shown.details(besides: cells?.targets)
                let notes = FoundTuneText.notes(shown.row, notImported: shown.notImported, saysHardToRead: true)
                if isOpen || !details.isEmpty || !notes.isEmpty {
                    HStack(alignment: .top, spacing: ReviewLayout.columnGap) {
                        HiddenCheckbox()
                        VStack(alignment: .leading, spacing: 4) {
                            FoundTuneNotes(details: details, notes: notes)
                            if isOpen {
                                MacFormSection {
                                    FoundTuneOwnFields(shown: shown, review: review, targets: cells?.targets)
                                    FoundTuneFields(shown: shown, review: review, genreFocus: $genreFocused)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    /// The status and the key of a tune whose table has no column for them.
    private struct FoundTuneOwnFields: View {
        let shown: ShownTune
        let review: ReviewSession
        let targets: [ColumnTarget]?

        var body: some View {
            if let targets {
                if !targets.contains(.status) {
                    MenuRow(TuneFieldLabels.status, value: StatusStyle.label(shown.status)) {
                        StatusChoices(shown: shown, review: review)
                    }
                }
                if !targets.contains(.key) {
                    MenuRow(
                        TuneFieldLabels.key, value: shown.row.tune.key ?? TuneFieldLabels.notSet,
                        isSet: shown.row.tune.key != nil
                    ) {
                        KeyChoices(shown: shown, review: review)
                    }
                }
            }
        }
    }
#endif
