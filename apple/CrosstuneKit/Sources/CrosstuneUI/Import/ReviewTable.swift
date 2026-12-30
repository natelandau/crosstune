import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// The opened table as the review shows it: a column over each of its values.
@MainActor
struct ReviewTable {
    let columns: [ImportColumn]
    let placement: TableColumnsPlacement
    private let table: ReadTable
    /// The place in the table of the row that each tune of the review came from. The tunes from beside
    /// the table have none.
    private let tableRows: [String: Int]

    /// Nil when the tunes came from no table.
    init?(_ model: ImportModel, review: ReviewSession, placement: TableColumnsPlacement) {
        guard let table = model.columns else { return nil }
        self.table = table
        self.placement = placement
        columns = model.importColumns
        tableRows = Dictionary(
            uniqueKeysWithValues: zip(review.rows, table.reading.tunes).map { ($0.key, $1.row) })
    }

    /// What the columns of the tunes go to. The menus of ``columns`` can be ahead of it while the
    /// table is read again.
    var targets: [ColumnTarget] { table.choices.targets }
    var hasTitle: Bool { table.choices.hasTitle }

    /// The rows to show while no column holds the titles.
    var plainRows: [PlainTableRow] { hasTitle ? [] : table.reading.firstRows.map(PlainTableRow.init) }

    /// The columns of one tune.
    func cells(of row: ReviewRow) -> TableTuneCells {
        TableTuneCells(
            targets: targets, names: columns.map(\.spokenName),
            written: tableRows[row.key].map(written) ?? columns.map { _ in "" })
    }

    /// What each cell of a row says.
    func written(row: Int) -> [String] {
        columns.map { table.found.table.shownText(row: row, column: $0.id) }
    }
}

/// What the columns of one tune show, by value, so a change to one tune redraws its row alone.
struct TableTuneCells: Equatable, Sendable {
    let targets: [ColumnTarget]
    /// The columns' names for a screen reader.
    let names: [String]
    /// What each cell of the table says.
    let written: [String]
}

/// A row of a table that gives no tune yet.
struct PlainTableRow: Identifiable, Sendable {
    /// The place of the row in the table.
    let id: Int
}

/// The values of a ``PlainTableRow``, to read while the columns are chosen.
struct PlainTableCells: View {
    let row: PlainTableRow
    let table: ReviewTable

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let written = table.written(row: row.id)
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                // An empty value would only leave a gap.
                ForEach(table.targets.indices.filter { !written[$0].isEmpty }, id: \.self) { column in
                    cell(written[column], column: column, width: nil)
                }
            }
        } else {
            TableColumnsRow(table.targets, placement: table.placement) { column, width in
                cell(written[column], column: column, width: width)
            }
        }
    }

    private func cell(_ text: String, column: Int, width: CGFloat?) -> WrittenCell {
        WrittenCell(
            text: text, columnName: table.columns[column].spokenName, isImported: table.targets[column].isImported,
            width: width)
    }
}

/// The values of a tune under the columns of its table.
struct TableTuneRow: View {
    let cells: TableTuneCells
    let shown: ShownTune
    let review: ReviewSession
    let placement: TableColumnsPlacement

    var body: some View {
        TableColumnsRow(cells.targets, placement: placement) { column, width in
            FoundTuneCell(
                target: cells.targets[column], columnName: cells.names[column], written: cells.written[column],
                shown: shown, review: review, width: width)
        }
    }
}

/// The names of the columns, each over its menu.
struct ColumnHeadings: View {
    let table: ReviewTable
    let model: ImportModel

    var body: some View {
        TableColumnsRow(table.targets, placement: table.placement, isHeading: true) { column, width in
            ColumnHeading(column: table.columns[column], model: model, width: width)
        }
    }
}

/// The name of a column over a menu of what it goes to.
struct ColumnHeading: View {
    let column: ImportColumn
    let model: ImportModel
    let width: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(column.name)
                .contentMask()
                .font(PageStyle.secondary)
                .foregroundStyle(.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                // The menu says the name.
                .accessibilityHidden(true)
            ValueMenu(
                label: column.buttonName, value: column.target.label, isSet: column.target != .dontImport,
                spokenValue: column.reason ?? column.samples, width: width
            ) {
                ColumnTargetChoices(column: column, model: model)
            }
            .accessibilityHint(ImportCopy.columnGoesTo)
        }
        .frame(width: width, alignment: .leading)
    }
}

/// What to know about the columns, over the table.
struct ColumnNotes: View {
    let columns: [ImportColumn]
    let model: ImportModel

    var body: some View {
        ForEach(columns.filter { $0.reason != nil }) { column in
            Text(ImportCopy.columnReason(column.name, column.reason ?? ""))
                .contentMask()
                .font(PageStyle.secondary)
                .foregroundStyle(.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        ColumnNamesToggle(model: model)
        ImportHelp(label: ImportCopy.helpWithColumns, destination: ImportCopy.columnsHelpURL)
    }
}
