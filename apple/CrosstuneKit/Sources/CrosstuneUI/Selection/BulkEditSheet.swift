import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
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
    @State private var nameEditors: BulkNameEditors

    init(entries: [CatalogEntry], instruments: Set<String>, bulk: BulkActions, onSaved: @escaping () -> Void) {
        self.entries = entries
        self.bulk = bulk
        self.onSaved = onSaved
        let form = BulkEditForm(entries: entries, instruments: instruments)
        let editors = BulkNameEditors()
        editors.limitRoom(to: form)
        _form = State(initialValue: form)
        _nameEditors = State(initialValue: editors)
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
            .modifier(BulkEditLifecycle(form: form, bulk: bulk, editors: nameEditors))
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
                    BulkStatusPicker(status: BulkStatusField.selection($form))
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
                        BulkStatusPicker(status: BulkStatusField.selection($form))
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
            .modifier(BulkEditLifecycle(form: form, bulk: bulk, editors: nameEditors))
            .shellSheet()
        }
    #endif

    private var details: [EditField] {
        form.fields.filter { $0 != .status && $0 != .key && $0.instrument == nil }
    }

    /// The lists of names, whose rows open the name editor.
    private var nameFields: [EditField] {
        form.fields.filter { $0.kind == .names }
    }

    /// A list of names over the names every selected tune has, or Mixed when they share none: a name
    /// added goes on every tune, a name removed comes off every tune, and a name only some hold
    /// stays.
    @ViewBuilder private func names(_ field: EditField) -> some View {
        if let editor = nameEditors.editor(field), let reported = reportedField(field) {
            NameListFormRow(
                label: field.label(played: form.instruments),
                names: $form[names: field],
                emptyText: form.placeholder(field),
                editor: editor, field: reported,
                onChangedEverywhere: { rename in
                    form.renamedEverywhere(rename)
                    nameEditors.limitRoom(to: form)
                    await nameEditors.reloadIndexes(from: store)
                })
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
        case .status, .key:
            // Never rows: `details` leaves out the status and the key, which have sections of
            // their own.
            EmptyView()
        case .composer, .learnedFrom:
            names(field)
        case .mode:
            BulkChoiceRow(field: field, form: $form, options: Vocabulary.modes, emptyChoice: BulkEditForm.clear)
        case .tuning(let instrument):
            BulkSuggestionRow(
                field: field, form: $form, suggestions: Vocabulary.tuningSuggestions[instrument] ?? [],
                rowLabel: Vocabulary.instrumentName(instrument, played: form.instruments),
                maxLength: Vocabulary.Limits.Tune.tuning)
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
            if let editor = nameEditors.editor(field) { form.commitPending(editor, for: field) }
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
    let editors: BulkNameEditors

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
        MenuRow(field.label(played: form.instruments), value: form.shown(field), isSet: form.value(field) != nil) {
            items
        }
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
            field.label(played: form.instruments), rowLabel: rowLabel, value: typed, suggestions: suggestions,
            maxLength: maxLength,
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
            label: field.label(played: form.instruments), day: form.isMixed(field) ? nil : form.text(field),
            placeholder: form.placeholder(field),
            onSet: { form.touch(field, .text($0)) }, onClear: { form.touch(field, .clear) })
    }
}
