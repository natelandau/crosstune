import CrosstuneCommands
import SwiftUI

/// What a column can go to, as the items of a menu. A tuning column that can be for several
/// instruments starts with those.
struct ColumnTargetChoices: View {
    let column: ImportColumn
    let model: ImportModel

    var body: some View {
        if column.offers.suggested.isEmpty {
            choices(column.offers.others)
        } else {
            Section(ImportCopy.suggested) { choices(column.offers.suggested) }
            Section(ImportCopy.moreTunings) { choices(column.offers.tunings) }
            Section(ImportCopy.otherColumns) { choices(column.offers.others) }
        }
    }

    private func choices(_ targets: [ColumnTarget]) -> some View {
        ForEach(targets, id: \.self) { target in
            MenuChoice(target.label, isChosen: target == column.target) {
                model.setTarget(target, forColumn: column.id)
            }
        }
    }
}

/// The switch that says whether the first row of a table is its column names.
struct ColumnNamesToggle: View {
    let model: ImportModel

    var body: some View {
        Toggle(
            ImportCopy.firstRowIsColumnNames,
            isOn: Binding {
                model.columnChoices?.headerRow != nil
            } set: {
                model.setFirstRowIsColumnNames($0)
            })
    }
}
