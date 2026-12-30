#if os(iOS)
    import CrosstuneCommands
    import CrosstuneDesign
    import SwiftUI

    /// Every tune in a regular iPad window, with its title, key, and status to change in place.
    struct ReviewTunesSection: View {
        let review: ReviewSession
        /// How many photos the tunes are on.
        let pageCount: Int

        @Environment(\.dynamicTypeSize) private var typeSize
        @Environment(\.legibilityWeight) private var legibilityWeight
        @ScaledMetric private var keyWidth = FoundTuneColumns.key
        @ScaledMetric private var statusWidth = FoundTuneColumns.status

        var body: some View {
            let widths = widths
            Section {
                // A row stacks at these sizes, so its values are in no column.
                if !typeSize.isAccessibilitySize { FoundTuneTableHeading(widths: widths) }
                ForEach(review.rows) { row in
                    FoundTuneTableRow(
                        shown: review.shownTune(row), cells: nil, widths: widths, review: review, placement: nil
                    )
                    .equatable()
                }
            } header: {
                ReviewTableHeader(
                    tuneCount: review.rows.count, pageCount: pageCount, note: ImportCopy.tapToChange)
            }
        }

        /// Larger text leaves a title little room, so the other columns are then no wider than their
        /// values need.
        private var widths: FoundTuneColumns.Widths {
            guard typeSize > .large, !typeSize.isAccessibilitySize else {
                return FoundTuneColumns.Widths(key: keyWidth, status: statusWidth)
            }
            let traits = UITraitCollection { traits in
                traits.preferredContentSizeCategory = UIContentSizeCategory(typeSize)
                traits.legibilityWeight = UILegibilityWeight(legibilityWeight)
            }
            let keys = Set(review.rows.map { FoundTuneCell.keyValue(of: $0.tune) })
            let statuses = StatusField.segments.map(\.label)
            return FoundTuneColumns.Widths(
                key: min(keyWidth, max(minimumTapTarget, MenuValueLabel.width(ofWidest: keys, traits: traits))),
                status: min(statusWidth, MenuValueLabel.width(ofWidest: statuses, traits: traits)))
        }
    }

    /// The tunes of a table in a regular iPad window, under the names and menus of its columns.
    struct ReviewTableSections: View {
        let table: ReviewTable
        let review: ReviewSession
        let model: ImportModel

        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            Section {
                ColumnNotes(columns: table.columns, model: model)
            } header: {
                ReviewTableHeader(
                    tuneCount: review.rows.count,
                    note: table.hasTitle ? ImportCopy.checkTheColumns : ImportCopy.chooseTitleColumn)
            }
            Section {
                // A row stacks at these sizes, so its values are in no column.
                if typeSize.isAccessibilitySize {
                    ForEach(table.columns) { ImportColumnRow(column: $0, model: model) }
                } else {
                    TableLine { ColumnHeadings(table: table, model: model) }
                }
                if table.hasTitle {
                    ForEach(review.rows) { row in
                        FoundTuneTableRow(
                            shown: review.shownTune(row), cells: table.cells(of: row), widths: nil, review: review,
                            placement: table.placement
                        )
                        .equatable()
                    }
                } else {
                    ForEach(table.plainRows) { row in
                        TableLine { PlainTableCells(row: row, table: table) }
                    }
                }
            }
        }
    }

    /// How many tunes there are and what to do with them, with Set for All.
    private struct ReviewTableHeader: View {
        let tuneCount: Int
        var pageCount = 0
        let note: String

        var body: some View {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    if tuneCount > 0 { Text(ImportCopy.tunesFound(tuneCount, onPages: pageCount)) }
                    Text(note)
                        .font(PageStyle.secondary)
                        .foregroundStyle(.textSecondary)
                }
                Spacer(minLength: 0)
                if tuneCount > 0 { SetForAllLink() }
            }
        }
    }

    /// Opens the page that sets a value on every tune.
    struct SetForAllLink: View {
        var body: some View {
            NavigationLink(ImportCopy.setForAll, value: ImportPage.setForAll)
                .buttonStyle(.text)
        }
    }

    /// A row of the table with no check and no arrow, with their room left free.
    private struct TableLine<Cells: View>: View {
        @ViewBuilder let cells: Cells

        var body: some View {
            HStack(spacing: FoundTuneColumns.spacing) {
                Color.clear.frame(width: minimumTapTarget, height: 0)
                cells.frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: minimumTapTarget, height: 0)
            }
        }
    }

    /// The widths that the headings and every row share when the tunes came from no table, so the
    /// columns line up.
    private enum FoundTuneColumns {
        static let targets: [ColumnTarget] = [.title, .key, .status]
        static let key: CGFloat = 88
        static let status: CGFloat = 116
        static let spacing: CGFloat = 12

        /// The widths at the person's text size. The title takes the rest.
        struct Widths: Equatable {
            let key: CGFloat
            let status: CGFloat
        }
    }

    /// The names of the columns. VoiceOver leaves them out, since each control has its own name.
    private struct FoundTuneTableHeading: View {
        let widths: FoundTuneColumns.Widths

        var body: some View {
            TableLine {
                HStack(spacing: FoundTuneColumns.spacing) {
                    Text(ColumnTarget.title.label)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(ColumnTarget.key.label)
                        .frame(width: widths.key, alignment: .leading)
                    Text(ColumnTarget.status.label)
                        .frame(width: widths.status, alignment: .leading)
                }
            }
            .font(PageStyle.secondary)
            .foregroundStyle(.textSecondary)
            .accessibilityHidden(true)
        }
    }

    /// One tune in a regular window, with its values to change in place.
    private struct FoundTuneTableRow: View, Equatable {
        let shown: ShownTune
        /// Nil when the tune came from no table.
        let cells: TableTuneCells?
        /// Nil when the tune came from a table, which has widths of its own.
        let widths: FoundTuneColumns.Widths?
        let review: ReviewSession
        let placement: TableColumnsPlacement?

        @Environment(\.dynamicTypeSize) private var typeSize
        @Environment(TunesPlace.self) private var tunesPlace: TunesPlace?

        nonisolated static func == (before: Self, after: Self) -> Bool {
            before.shown == after.shown && before.cells == after.cells && before.widths == after.widths
                && before.review === after.review
        }

        var body: some View {
            // A row that scrolls sideways has no baseline to line up with.
            HStack(alignment: cells == nil ? .firstTextBaseline : .top, spacing: FoundTuneColumns.spacing) {
                IncludedCheck(shown: shown, review: review)
                VStack(alignment: .leading, spacing: 2) {
                    values
                        // Another review can hold another tune under the key of a field in use.
                        .id(review.id)
                    FoundTuneNotes(
                        details: shown.details(besides: cells?.targets),
                        notes: FoundTuneText.notes(
                            shown.row, notImported: shown.notImported, saysHardToRead: true),
                        line: shown.lineToCheck)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                NavigationLink(value: ImportPage.editTune(row: shown.id)) {
                    // A link in a list takes no size from a button style. The columns of every row and
                    // of the headings share one width, so this must be as wide as the room that
                    // ``TableLine`` leaves.
                    Image(systemName: "chevron.forward")
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(width: minimumTapTarget, height: minimumTapTarget)
                }
                // The label's own arrow is the touch target, so the list draws no second one.
                .navigationLinkIndicatorVisibility(.hidden)
                .accessibilityLabel(ImportCopy.editTune(shown.name))
                .contentMask()
            }
            .background {
                if let tunesPlace { TuneRowMarker(row: shown.id, place: tunesPlace).accessibilityHidden(true) }
            }
        }

        @ViewBuilder private var values: some View {
            if typeSize.isAccessibilitySize {
                // Large text leaves no room for the menus beside the title.
                VStack(alignment: .leading, spacing: 4) {
                    if let cells {
                        ForEach(cells.targets.indices, id: \.self) { index in
                            // An empty value would only leave a gap.
                            if cells.targets[index].isEditedInPlace || !cells.written[index].isEmpty {
                                cell(
                                    cells.targets[index], name: cells.names[index], written: cells.written[index],
                                    width: nil)
                            }
                        }
                    } else {
                        ForEach(FoundTuneColumns.targets, id: \.self) { cell($0, name: $0.label, width: nil) }
                    }
                }
            } else if let cells, let placement {
                TableTuneRow(cells: cells, shown: shown, review: review, placement: placement)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: FoundTuneColumns.spacing) {
                    cell(.title, name: ColumnTarget.title.label, width: nil)
                    cell(.key, name: ColumnTarget.key.label, width: widths?.key)
                    cell(.status, name: ColumnTarget.status.label, width: widths?.status)
                }
            }
        }

        private func cell(
            _ target: ColumnTarget, name: String, written: String = "", width: CGFloat?
        ) -> FoundTuneCell {
            FoundTuneCell(
                target: target, columnName: name, written: written, shown: shown, review: review, width: width)
        }
    }

    extension ColumnTarget {
        /// Whether a cell under it is a control of its own.
        fileprivate var isEditedInPlace: Bool { self == .title || self == .key || self == .status }
    }
#endif
