import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// What a notes field saves through: a tune's model, or a recording's.
@MainActor
protocol NotesFieldModel: AnyObject {
    /// Why the last notes write did not land, or nil.
    var notesFailure: String? { get }
    /// Saves the notes as typed.
    func writeNotes(_ notes: String)
    /// Reports that a visit to the field began or ended.
    func noteEditing(began: Bool)
}

extension TuneModel: NotesFieldModel {
    var notesFailure: String? { failure(at: .notes) }
}

/// The words of a notes field, for every page that has one.
enum NotesFieldText {
    static let placeholder = "Write a note…"
    static let savesAsYouType = "Saves as you type"
    static let done = "Done"
}

/// A tune's or recording's notes, typed straight into the page. Each change saves as it is
/// typed; the edit is reported once per visit to the field, as it is left or the page goes.
/// While the field or its Done holds focus, a line under it says so and offers Done, a visible
/// way to finish.
struct NotesField<Model: NotesFieldModel>: View {
    let model: Model
    /// The notes as stored.
    let stored: String?
    /// The most characters the notes hold: the tune's, unless the recording passes its own.
    var limit = Vocabulary.Limits.Tune.notes

    /// What the field shows: the stored notes, except while being edited, when it keeps what was
    /// typed so a save echoing back never moves the caret.
    @State private var text = ""
    @State private var session = Session()

    /// The notes' editing session, opened on focus and closed once on blur or as the field
    /// goes, so every session the model hears open it also hears close.
    struct Session {
        private var open = false

        /// The change to report as the field's focus changes, or nil when there is none.
        mutating func focus(_ focused: Bool) -> Bool? {
            guard focused != open else { return nil }
            open = focused
            return focused
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextFieldDoneGroup(doneTitle: NotesFieldText.done, spacing: 6, onEditingChange: editingChanged) { editing in
                field(editing: editing)
            } line: { done in
                editingLine(done)
            }
            if let failure = model.notesFailure {
                FailureText(failure)
            }
        }
    }

    private func field(editing: Bool) -> some View {
        editor
            .characterLimit(limit, text: typed)
            .onAppear { text = stored ?? "" }
            // Unfocused, the field follows the stored notes, saves still landing included.
            .onChange(of: stored) { _, notes in
                if !editing { text = notes ?? "" }
            }
            // Leaving the page with the field focused ends the session without a blur.
            .onDisappear {
                if let began = session.focus(false) { model.noteEditing(began: began) }
            }
    }

    private func editingChanged(_ isEditing: Bool) {
        if let began = session.focus(isEditing) { model.noteEditing(began: began) }
    }

    private func editingLine(_ done: TextFieldDoneButton) -> some View {
        HStack(spacing: 8) {
            Text(NotesFieldText.savesAsYouType)
                .font(PageStyle.secondary)
                .foregroundStyle(.textSecondary)
            Spacer(minLength: 0)
            done
        }
    }

    /// Writes each change to the store as it is typed, in the order typed.
    private var typed: Binding<String> {
        Binding {
            text
        } set: { next in
            text = next
            model.writeNotes(next)
        }
    }

    private var editor: some View {
        MultilineTextField(TuneScreen.notesHeader, text: typed, prompt: NotesFieldText.placeholder)
    }
}
