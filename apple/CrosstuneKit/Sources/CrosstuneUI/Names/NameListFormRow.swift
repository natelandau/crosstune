import CrosstuneAnalytics
import CrosstuneDesign
import SwiftUI

/// A list of names as a row of a form, such as the tune form's Composer: the names as capsules,
/// or Not Set, where one tap opens the same name editor the tune page opens. Closing the editor
/// sets the row, adding a name still typed; Escape drops what the editor changed.
struct NameListFormRow: View {
    let label: String
    @Binding var names: [String]
    let editor: NameListEditorModel
    let field: NameListField
    /// Runs with each Change Everywhere, for a form that holds other lists of names to rename.
    let onChangedEverywhere: (NameRename) async -> Void

    @Environment(\.analytics) private var analytics
    @State private var isEditing = false

    /// The row's accessible name: its label, then every name, or Not Set with none.
    static func accessibilityLabel(_ label: String, names: [String]) -> String {
        AttributeColumnRow(id: label, label: label, text: nil, names: names)
            .accessibilityLabel(emptyText: TuneFieldLabels.notSet)
    }

    var body: some View {
        LabeledContent {
            Button {
                isEditing = true
            } label: {
                value
            }
            .formValueButtonStyle()
            .accessibilityLabel(Self.accessibilityLabel(label, names: names))
        } label: {
            // The button carries the name, so VoiceOver reads it once.
            Text(label)
                .accessibilityHidden(true)
        }
        .attributeEditor(
            isPresented: $isEditing, label: label, session: session, layout: .textField,
            onCommit: { names = $0 },
            content: { controls in AttributeEditorStack { editorBody(controls.draft) } })
    }

    @ViewBuilder private var value: some View {
        if names.isEmpty {
            Text(TuneFieldLabels.notSet)
        } else {
            NameChips(names: names)
                .contentMask()
        }
    }

    /// One opening of the editor, on the names the row holds now. A name still typed is added
    /// as the editor saves and dropped on Escape.
    private var session: AttributeEditSession<[String]> {
        AttributeEditSession(
            stored: names,
            willEnd: { [editor] draft, saves in
                if saves { editor.commitPending(names: &draft) } else { editor.discardPending() }
            })
    }

    private func editorBody(_ draft: Binding<[String]>) -> some View {
        let field = field
        let analytics = analytics
        return NameListEditor(
            label: label, names: draft, model: editor,
            onRenamed: { analytics.send(.nameRenamed(scope: $0, field: field)) },
            onChangedEverywhere: onChangedEverywhere)
    }
}
