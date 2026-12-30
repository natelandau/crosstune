import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// Shows what each column of a table goes to, and lets the person change it. A large window has the
/// same choices over the tunes of the review.
struct ColumnsPage: View {
    let model: ImportModel

    var body: some View {
        if let table = model.columns, let choices = model.columnChoices {
            ImportForm { sections(table, choices) }
        }
    }

    @ViewBuilder private func sections(_ table: ReadTable, _ choices: ColumnChoices) -> some View {
        let columns = ImportColumn.all(of: table, choices: choices)
        ReviewSection {
            ReviewQuestion(
                reasons: [ImportCopy.columnsFound(tunes: table.tuneCount, columns: columns.count)],
                question: ImportCopy.columnsNote)
            if choices.leftToChoose > 0 {
                Text(ImportCopy.leftToChoose(choices.leftToChoose))
                    .foregroundStyle(.textSecondary)
            }
        }
        ReviewSection(
            ImportCopy.yourColumns,
            note: choices.newlyPlayed.isEmpty ? nil : ImportCopy.turnsOn(choices.newlyPlayed)
        ) {
            if !choices.hasTitle {
                FailureText(ImportCopy.chooseTitleColumn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(columns) { ImportColumnRow(column: $0, model: model) }
        }
        ReviewSection {
            ColumnNamesToggle(model: model)
        }
        ReviewSection {
            ImportHelp(label: ImportCopy.helpWithColumns, destination: ImportCopy.columnsHelpURL)
        }
    }
}

/// One column: its name and first values, and a menu of what it goes to.
struct ImportColumnRow: View {
    let column: ImportColumn
    let model: ImportModel

    var body: some View {
        Menu {
            ColumnTargetChoices(column: column, model: model)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(column.name)
                        .contentMask()
                        .font(PageStyle.body)
                        .foregroundStyle(.textPrimary)
                    if !column.samples.isEmpty {
                        Text(column.samples)
                            .contentMask()
                            .font(PageStyle.secondary)
                            .foregroundStyle(.textSecondary)
                    }
                    if let reason = column.reason {
                        Text(reason)
                            .font(PageStyle.secondary)
                            .foregroundStyle(.textPrimary)
                            .padding(.top, 2)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                MenuValueLabel(value: column.target.label, isSet: column.target != .dontImport)
                    .font(PageStyle.secondary.weight(column.target == .dontImport ? .regular : .semibold))
            }
            .padding(.vertical, 4)
            .frame(minHeight: minimumTapTarget)
            .contentShape(.rect)
        }
        .labelMenuAppearance(ring: .rounded)
        .accessibilityLabel(column.buttonName)
        .accessibilityValue([column.samples, column.reason ?? ""].filter { !$0.isEmpty }.joined(separator: ". "))
        .accessibilityHint(ImportCopy.columnGoesTo)
        .contentMask()
    }
}
