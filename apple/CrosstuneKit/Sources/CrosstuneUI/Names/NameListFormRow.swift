import CrosstuneAnalytics
import CrosstuneDesign
import SwiftUI

/// A list of names as a row of a form, such as the tune form's Composer: the names as capsules,
/// or its empty text, where one tap opens the same name editor the tune page opens. Each change in
/// the editor reaches the row at once, so a form saved with the editor still open saves it; closing
/// the editor adds a name still typed, and Escape puts back the names it opened on.
struct NameListFormRow: View {
    let label: String
    @Binding var names: [String]
    /// What the row says when it shows no name.
    var emptyText = TuneFieldLabels.notSet
    let editor: NameListEditorModel
    let field: NameListField
    /// Runs with each Change Everywhere, for a form that holds other lists of names to rename.
    let onChangedEverywhere: (NameRename) async -> Void

    @Environment(\.analytics) private var analytics
    @State private var isEditing = false
    /// The names the open editor started from, which Escape puts back.
    @State private var opened: [String] = []

    /// The row's accessible name: its label, then every name, or `emptyText` with none.
    static func accessibilityLabel(
        _ label: String, names: [String], emptyText: String = TuneFieldLabels.notSet
    ) -> String {
        AttributeColumnRow(id: label, label: label, text: nil, names: names)
            .accessibilityLabel(emptyText: emptyText)
    }

    var body: some View {
        LabeledContent {
            Button {
                opened = names
                isEditing = true
            } label: {
                value
            }
            .formValueButtonStyle()
            .accessibilityLabel(Self.accessibilityLabel(label, names: names, emptyText: emptyText))
        } label: {
            // The button carries the name, so VoiceOver reads it once.
            Text(label)
                .accessibilityHidden(true)
        }
        .attributeEditor(
            isPresented: $isEditing, label: label,
            session: Self.session(names: $names, opened: $opened, editor: editor), layout: .textField,
            onCommit: { edited, _ in
                names = edited
                return true
            },
            content: { controls in
                AttributeEditorStack { editorBody(Self.writingThrough(controls.draft, to: $names)) }
            })
    }

    /// One opening of the editor, on the names the row holds now. A saving close adds a name
    /// still typed to the row's names and ends on them, never on a draft older than a name the
    /// form added itself, as a failed save does; Escape drops it and puts back `opened`.
    static func session(
        names: Binding<[String]>, opened: Binding<[String]>, editor: NameListEditorModel
    ) -> AttributeEditSession<[String]> {
        AttributeEditSession(
            stored: names.wrappedValue,
            willEnd: { draft, saves in
                if saves {
                    var current = names.wrappedValue
                    editor.commitPending(names: &current)
                    names.wrappedValue = current
                    draft = current
                    // A reopening after a size-class change starts from what this one saved.
                    opened.wrappedValue = draft
                } else {
                    editor.discardPending()
                    names.wrappedValue = opened.wrappedValue
                }
            })
    }

    /// The editor's draft with each change also written to the row's names, so the form's Save
    /// never depends on the editor closing first.
    static func writingThrough(_ draft: Binding<[String]>, to names: Binding<[String]>) -> Binding<[String]> {
        Binding {
            draft.wrappedValue
        } set: {
            draft.wrappedValue = $0
            names.wrappedValue = $0
        }
    }

    @ViewBuilder private var value: some View {
        if names.isEmpty {
            Text(emptyText)
        } else {
            NameChips(names: names, alignment: .trailing)
                .contentMask()
        }
    }

    private func editorBody(_ draft: Binding<[String]>) -> some View {
        let field = field
        let analytics = analytics
        return NameListEditor(
            label: label, names: draft, model: editor,
            onRenamed: { analytics.send(.nameRenamed(scope: $0, field: field)) },
            onChangedEverywhere: { rename in
                // The store holds the new spelling, so Escape must not put back the old one.
                opened = rename.applied(to: opened)
                await onChangedEverywhere(rename)
            })
    }
}
