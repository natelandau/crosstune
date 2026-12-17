import CrosstuneAnalytics
import SwiftUI

/// A list of names as one field of a form, such as the tune form's Composer: the name editor,
/// unfocused as the form opens, reporting each rename. Self-contained, so a form can place it in
/// a section of its own or among its other rows.
struct NameListFormField: View {
    let label: String
    @Binding var names: [String]
    let editor: NameListEditorModel
    let field: NameListField
    /// Runs with each Change Everywhere, for a form that holds other lists of names to rename.
    let onChangedEverywhere: (NameRename) async -> Void

    @Environment(\.analytics) private var analytics

    var body: some View {
        let field = field
        let analytics = analytics
        NameListEditor(
            label: label, names: $names, model: editor, focusesOnAppear: false,
            onRenamed: { analytics.send(.nameRenamed(scope: $0, field: field)) },
            onChangedEverywhere: onChangedEverywhere)
    }
}
