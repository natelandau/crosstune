import CrosstuneDesign
import SwiftUI

/// The tune's details that have a value and the tuning of each instrument played, set or not, each
/// a row that edits in place, then Add Detail…, a menu of the empty ones left. A tune always has a
/// status, so Details always has a row. In a wide column the rows sit in a grid of label over
/// value; in a narrow one, in an outlined box of rows.
///
/// Every field that holds a value shows here, those with a button under the title too, and
/// their rows open the same menus. Add Detail… offers every field with no row and opens its
/// editor, or sets a field with no editor at once.
///
/// The rows belong to `model`'s tune: a new tune tears them down, so an open editor saves to
/// the tune it was opened for, through that tune's own model.
struct TuneDetails: View {
    nonisolated static let addDetail = "Add Detail…"

    let model: TuneModel
    let detail: TuneDetail
    /// Whether the page's column is wide enough for the grid, from ``TunePageColumn/isWide(contentWidth:)``.
    let isWide: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The field whose editor Add Detail… opened. Held until the editor closes, so an editor that
    /// saves and stays open, such as the key's, outlives its field leaving the menu.
    @State private var adding: AttributeRow?

    /// The fields Details shows and the empty fields Add Detail… offers, each in their usual
    /// order, from one pass over the tune's fields.
    nonisolated static func fields(for detail: TuneDetail) -> (shown: [AttributeRow], addable: [AttributeRow]) {
        var shown: [AttributeRow] = []
        var addable: [AttributeRow] = []
        for row in AttributeRows.rows(detail) {
            switch row.id {
            case .tuning:
                shown.append(row)
            case .capo where row.text == nil:
                // Its tuning's menu sets it.
                break
            default:
                if row.text != nil { shown.append(row) } else { addable.append(row) }
            }
        }
        return (shown, addable)
    }

    /// The fields Details shows, in their usual order.
    nonisolated static func rows(for detail: TuneDetail) -> [AttributeRow] {
        fields(for: detail).shown
    }

    /// The empty fields Add Detail… offers, in their usual order.
    nonisolated static func addableFields(for detail: TuneDetail) -> [AttributeRow] {
        fields(for: detail).addable
    }

    /// Whether the Add Detail… row shows: while it offers a field, and while an editor it opened
    /// is open, since that editor is anchored on the row and closes with it.
    nonisolated static func showsAddDetail(addable: [AttributeRow], adding: AttributeRow?) -> Bool {
        !addable.isEmpty || adding != nil
    }

    var body: some View {
        let (rows, addable) = Self.fields(for: detail)
        PageSection(AttributeCopy.detailsGroup) {
            if isWide {
                grid(rows, addable: addable)
            } else {
                box(rows, addable: addable)
            }
            failure
        }
        // A field Add Detail… sets slides into its usual place, the rows below making room.
        .animation(Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion), value: rows.map(\.id))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(AttributeCopy.attributesLabel)
        .id(model.tuneID)
    }

    /// Label over value, as many columns as the width holds, Add Detail… in the last cell. The
    /// rows' own insets hang outside the grid, so their text lines up with the heading.
    private func grid(_ rows: [AttributeRow], addable: [AttributeRow]) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: PageStyle.detailsGridMinColumnWidth), alignment: .topLeading)],
            alignment: .leading, spacing: 0
        ) {
            ForEach(rows) { row in
                DetailRow(model: model, detail: detail, row: row, layout: .column, arrangement: .stacked)
            }
            if Self.showsAddDetail(addable: addable, adding: adding) {
                addDetailRow(addable, column: true)
            }
        }
        .padding(.horizontal, -AttributesLayout.column.textInset)
    }

    /// One row each, label leading and value trailing, Add Detail… last.
    private func box(_ rows: [AttributeRow], addable: [AttributeRow]) -> some View {
        let arrangement = AttributeRowArrangement.arrangement(
            .beside, accessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return AttributesGroup(outlined: true) {
            ForEach(rows) { row in
                DetailRow(model: model, detail: detail, row: row, layout: .card, arrangement: arrangement)
            }
            if Self.showsAddDetail(addable: addable, adding: adding) {
                addDetailRow(addable, column: false)
            }
        }
    }

    @ViewBuilder private var failure: some View {
        if let failure = model.failure(at: .details) {
            FailureText(failure)
        }
    }

    /// Add Detail… as a row, the whole row taking the tap: a menu of the empty fields, each of
    /// which opens its field's editor anchored on the row.
    private func addDetailRow(_ addable: [AttributeRow], column: Bool) -> some View {
        LabelMenu(ring: .rounded) {
            ForEach(addable) { field in
                Button(field.label) {
                    if let write = field.id.addingWrite {
                        model.writeDetail(write)
                    } else {
                        adding = field
                    }
                }
            }
        } label: {
            Text(Self.addDetail)
                .foregroundStyle(Palette.accent)
                .attributeRowInsets(column: column)
                .contentShape(.rect)
        }
        .background {
            if let field = adding {
                Color.clear
                    .attributeEditor(
                        for: field.id, detail: detail, isPresented: .presenting(field, in: $adding),
                        label: field.label, write: model.writeDetail)
            }
        }
        .attributeRowMargin(column: column)
    }
}

/// One field: its label and value, which opens the field's menu, as its button under the
/// title does, or else the field's editor anchored on the row.
private struct DetailRow: View {
    let model: TuneModel
    let detail: TuneDetail
    let row: AttributeRow
    let layout: AttributesLayout
    let arrangement: AttributeRowArrangement

    @State private var editing = false

    var body: some View {
        if let kind = PropertyMenuKind(row: row.id) {
            TunePropertyMenu(
                kind: kind, detail: detail, style: .row, name: row.label, value: row.text, write: model.writeDetail
            ) {
                AttributeRowLabel(
                    row: row.columnRow, layout: layout, arrangement: arrangement, emptyText: TuneFieldLabels.notSet)
            }
            .attributeRowMargin(column: layout == .column)
        } else {
            AttributeRowButton(
                row: row.columnRow, layout: layout, arrangement: arrangement, emptyText: TuneFieldLabels.notSet
            ) {
                editing = true
            }
            .attributeEditor(
                for: row.id, detail: detail, isPresented: $editing, label: row.label, write: model.writeDetail)
        }
    }
}

/// A dashed button's face for adding a part a page lacks, such as Add Lyrics: its words in the
/// accent with an icon, a plus unless another is given, across the column.
struct DashedAddButtonLabel: View {
    let title: String
    var systemImage = "plus"

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PageStyle.surfaceRadius)
        Label(title, systemImage: systemImage)
            .font(PageStyle.body)
            .foregroundStyle(Palette.accent)
            .padding(.horizontal, PageStyle.attributesCardInset)
            .frame(maxWidth: .infinity, minHeight: PageStyle.attributeRowHeight)
            .overlay {
                shape.strokeBorder(Palette.borderStrong, style: PageStyle.dashedOutline)
            }
            .contentShape(shape)
    }
}
