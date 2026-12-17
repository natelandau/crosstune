import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// The tune form's shared fields over many tunes at once. Each row shows the value every
/// selected tune shares, Not set when none holds one, or Mixed when they disagree; only a row
/// the musician touches is written, and Save with nothing touched closes with no write.
struct BulkEditSheet: View {
    let entries: [CatalogEntry]
    let bulk: BulkActions
    /// Runs once the save lands, before the sheet closes.
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.store) private var store
    @State private var form: BulkEditForm
    @State private var composerEditor = NameListEditorModel()
    @State private var learnedFromEditor = NameListEditorModel()

    init(entries: [CatalogEntry], instruments: Set<String>, bulk: BulkActions, onSaved: @escaping () -> Void) {
        self.entries = entries
        self.bulk = bulk
        self.onSaved = onSaved
        _form = State(initialValue: BulkEditForm(entries: entries, instruments: instruments))
    }

    var body: some View {
        #if os(macOS)
            MacSheet(
                title: BulkActionText.editTitle(entries.count), subtitle: BulkEditForm.footnote, size: .longForm,
                cancel: .cancel(TuneFormSheet.cancel, isEnabled: !bulk.isPending) { dismiss() },
                primary: .init(TuneFormSheet.save, isEnabled: !bulk.isPending, action: save),
                openingFocus: .firstField
            ) {
                macForm
            }
            .modifier(BulkEditLifecycle(form: form, bulk: bulk, editors: [composerEditor, learnedFromEditor]))
            .shellSheet()
        #else
            phoneBody
        #endif
    }

    #if os(macOS)
        private var macForm: some View {
            MacFormScroll {
                if let failure = bulk.editFailure {
                    FailureText(failure)
                }
                MacFormSection(TuneFieldLabels.status, caption: mixedCaption(.status), card: false) {
                    BulkStatusPicker(form: $form)
                }
                MacFormSection(TuneFieldLabels.key, caption: mixedCaption(.key), card: false) {
                    KeyChooser(key: keyBinding, isMixed: form.isMixed(.key))
                }
                let tunings = form.fields.filter { $0.instrument != nil }
                if !tunings.isEmpty {
                    MacFormSection(TuneFieldLabels.tuning) {
                        ForEach(tunings, id: \.self) { row($0) }
                    }
                }
                MacFormSection(TuneFieldLabels.details) {
                    ForEach(details, id: \.self) { row($0) }
                }
                ForEach(nameFields, id: \.self) { field in
                    MacFormSection(field.label, card: false) { names(field) }
                }
            }
        }

        /// Mixed on a section's heading line, when the tunes disagree on its one field.
        private func mixedCaption(_ field: EditField) -> String? {
            form.isMixed(field) ? BulkEditForm.mixed : nil
        }
    #endif

    #if os(iOS)
        private var phoneBody: some View {
            NavigationStack {
                GroupedForm {
                    Section {
                        if let failure = bulk.editFailure {
                            Text(failure)
                                .foregroundStyle(Palette.danger)
                        }
                    } footer: {
                        Text(BulkEditForm.footnote)
                    }
                    Section {
                        BulkStatusPicker(form: $form)
                    } header: {
                        Text(TuneFieldLabels.status)
                    } footer: {
                        if form.isMixed(.status) {
                            Text(BulkEditForm.mixed)
                        }
                    }
                    Section {
                        KeyChooser(key: keyBinding, isMixed: form.isMixed(.key))
                            .chipRowInsets()
                            .listRowBackground(Color.clear)
                    } header: {
                        Text(TuneFieldLabels.key)
                    } footer: {
                        if form.isMixed(.key) {
                            Text(BulkEditForm.mixed)
                        }
                    }
                    let tunings = form.fields.filter { $0.instrument != nil }
                    if !tunings.isEmpty {
                        Section(TuneFieldLabels.tuning) {
                            ForEach(tunings, id: \.self) { row($0) }
                        }
                    }
                    Section(TuneFieldLabels.details) {
                        ForEach(details, id: \.self) { row($0) }
                    }
                    ForEach(nameFields, id: \.self) { field in
                        Section(field.label) { names(field) }
                    }
                }
                .navigationTitle(BulkActionText.editTitle(entries.count))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(TuneFormSheet.cancel) { dismiss() }
                            .disabled(bulk.isPending)
                    }
                    ConfirmToolbarItem {
                        AsyncButton(closesOnSuccess: true, action: store) {
                            Text(TuneFormSheet.save)
                        }
                    }
                }
            }
            .modifier(BulkEditLifecycle(form: form, bulk: bulk, editors: [composerEditor, learnedFromEditor]))
            .shellSheet()
        }
    #endif

    private var details: [EditField] {
        form.fields.filter { $0 != .status && $0 != .key && $0.instrument == nil && $0.kind != .names }
    }

    /// The lists of names, each in a section of its own after Details, since each holds a list.
    private var nameFields: [EditField] {
        form.fields.filter { $0.kind == .names }
    }

    /// A list of names over the names every selected tune has, with no Mixed: a name added goes
    /// on every tune, a name removed comes off every tune, and a name only some hold stays.
    @ViewBuilder private func names(_ field: EditField) -> some View {
        if let editor = editor(field), let reported = reportedField(field) {
            NameListFormField(
                label: field.label,
                names: Binding {
                    form.names(field)
                } set: {
                    form.setNames($0, for: field)
                },
                editor: editor, field: reported,
                onChangedEverywhere: { rename in
                    form.renamedEverywhere(rename)
                    // Neither editor offers the old spelling once the library holds the new one.
                    for editor in [composerEditor, learnedFromEditor] { await editor.loadIndex(from: store) }
                })
        }
    }

    private func editor(_ field: EditField) -> NameListEditorModel? {
        switch field {
        case .composer: composerEditor
        case .learnedFrom: learnedFromEditor
        default: nil
        }
    }

    private func reportedField(_ field: EditField) -> NameListField? {
        switch field {
        case .composer: .composer
        case .learnedFrom: .learnedFrom
        default: nil
        }
    }

    @ViewBuilder private func row(_ field: EditField) -> some View {
        switch field {
        case .status, .key, .composer, .learnedFrom:
            // Never rows: `details` leaves out the status, the key, and the lists of names, which
            // have sections of their own.
            EmptyView()
        case .mode:
            BulkChoiceRow(field: field, form: $form, options: Vocabulary.modes, emptyChoice: BulkEditForm.clear)
        case .tuning(let instrument):
            BulkSuggestionRow(
                field: field, form: $form, suggestions: Vocabulary.tuningSuggestions[instrument] ?? [],
                rowLabel: Vocabulary.instrumentLabel(instrument), maxLength: Vocabulary.Limits.Tune.tuning)
        case .genre:
            BulkSuggestionRow(
                field: field, form: $form, suggestions: Vocabulary.genres, maxLength: Vocabulary.Limits.Tune.genre)
        case .tuneType:
            BulkSuggestionRow(
                field: field, form: $form, suggestions: Vocabulary.tuneTypes,
                maxLength: Vocabulary.Limits.Tune.tuneType)
        case .timeSignature:
            BulkChoiceRow(
                field: field, form: $form, options: Vocabulary.timeSignatures, emptyChoice: BulkEditForm.clear)
        case .partStructure:
            BulkSuggestionRow(
                field: field, form: $form, suggestions: Vocabulary.partStructures,
                maxLength: Vocabulary.Limits.Tune.partStructure, kind: .capitals)
        case .isCrooked:
            BulkChoiceRow(
                field: field, form: $form, options: [BulkEditForm.yes, BulkEditForm.no],
                emptyChoice: BulkEditForm.keep)
        case .learnedOn:
            BulkDateRow(field: field, form: $form)
        }
    }

    private var keyBinding: Binding<String> {
        Binding {
            form.text(.key)
        } set: { typed in
            form.touch(.key, typed.isEmpty ? .clear : .text(typed))
        }
    }

    private func save() {
        Task { await store() }
    }

    /// Writes what a row changed and closes; with nothing changed it closes with no write. A name
    /// still typed in a list of names is added first.
    private func store() async {
        for field in nameFields {
            if let editor = editor(field) { form.commitPending(editor, for: field) }
        }
        let edited = form.isEdited
        guard await bulk.save(entries, form: form) else { return }
        if edited { onSaved() }
        dismiss()
    }
}

private struct BulkEditLifecycle: ViewModifier {
    let form: BulkEditForm
    let bulk: BulkActions
    let editors: [NameListEditorModel]

    func body(content: Content) -> some View {
        content
            // A touched row leaves only through Cancel, and nothing leaves while the save runs.
            .interactiveDismissDisabled(form.holdsWork(editors) || bulk.isPending)
            .onAppear { bulk.beginEditing() }
    }
}

/// A field picked from a menu of choices across many tunes. Its empty choice, when it has one,
/// is named for what it does: Clear empties the field on every tune, Keep changes none.
private struct BulkChoiceRow: View {
    let field: EditField
    @Binding var form: BulkEditForm
    let options: [String]
    var emptyChoice: String?

    var body: some View {
        MenuRow(field.label, value: form.shown(field), isSet: form.value(field) != nil) { items }
    }

    @ViewBuilder private var items: some View {
        if let emptyChoice {
            choice(emptyChoice, isCurrent: false) {
                form.touch(field, field.kind == .yesNo ? nil : .clear)
            }
        }
        ForEach(SuggestionPicker.choices(options, value: current), id: \.self) { option in
            choice(option, isCurrent: option == current) {
                form.touch(field, value(option))
            }
        }
    }

    /// The row's value as its choices name it.
    private var current: String {
        switch form.value(field) {
        case .text(let text): text
        case .flag(let flag): flag ? BulkEditForm.yes : BulkEditForm.no
        case nil: ""
        }
    }

    private func value(_ option: String) -> TouchedValue {
        field.kind == .yesNo ? .flag(option == BulkEditForm.yes) : .text(option)
    }

    /// A toggle, so the check reads as the choice's state rather than as an icon.
    private func choice(_ title: String, isCurrent: Bool, action: @escaping () -> Void) -> some View {
        Toggle(
            title,
            isOn: Binding {
                isCurrent
            } set: { _ in
                action()
            })
    }
}

/// An open vocabulary across many tunes, typed straight in. Where the tunes disagree the field
/// is empty under a Mixed prompt until typed into, and Mixed among the suggestions puts it back.
/// Deleting the text empties the field on every tune.
private struct BulkSuggestionRow: View {
    let field: EditField
    @Binding var form: BulkEditForm
    let suggestions: [String]
    /// The row's visible label, where a section header already names half the field.
    var rowLabel: String?
    var maxLength: Int?
    var kind: TextEntryKind = .name

    var body: some View {
        SuggestionField(
            field.label, rowLabel: rowLabel, value: typed, suggestions: suggestions, maxLength: maxLength,
            keep: form.summary(field) == .mixed
                ? SuggestionField.Keep(
                    label: BulkEditForm.mixed, kept: form.isMixed(field), onKeep: { form.touch(field, nil) })
                : nil,
            kind: kind)
    }

    private var typed: Binding<String> {
        Binding {
            form.text(field)
        } set: { text in
            form.touch(field, text.isEmpty ? .clear : .text(text))
        }
    }
}

/// The learned-on day across many tunes: the shared day, Not Set, or Mixed, where a tap opens
/// the calendar.
private struct BulkDateRow: View {
    let field: EditField
    @Binding var form: BulkEditForm

    var body: some View {
        DateValueRow(
            label: field.label, day: form.isMixed(field) ? nil : form.text(field),
            placeholder: form.placeholder(field),
            onSet: { form.touch(field, .text($0)) }, onClear: { form.touch(field, .clear) })
    }
}
