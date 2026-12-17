import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import GRDB
import SwiftUI
import os

/// What a choice in an editor's body does to the open editor.
enum AttributeChoice<Value: Equatable & Sendable>: Equatable, Sendable {
    /// Held as the draft, saved when the editor closes.
    case draft(Value)
    /// Saved now, with the editor left open for the rest of the attribute.
    case stay(Value)
    /// Saved now, and the editor closes.
    case close(Value)
}

/// One attribute's in-place edit: the value its editor opens on and the write a saved value makes.
struct AttributeEdit<Value: Equatable & Sendable> {
    let session: AttributeEditSession<Value>
    let patch: @Sendable (Value) -> AttributePatch

    private static func values(_ detail: TuneDetail) -> TuneFormValues {
        TuneFormValues(tune: detail.tune, userTune: detail.userTune)
    }
}

extension AttributeEdit where Value == String {
    private static func text(
        _ detail: TuneDetail, _ field: WritableKeyPath<TuneFormValues, String> & Sendable
    ) -> Self {
        Self(session: .text(values(detail)[keyPath: field])) { value in { $0[keyPath: field] = value } }
    }

    static func timeSignature(_ detail: TuneDetail) -> Self { text(detail, \.timeSignature) }
    static func partStructure(_ detail: TuneDetail) -> Self { text(detail, \.partStructure) }
    static func genre(_ detail: TuneDetail) -> Self { text(detail, \.genre) }
    static func alternateTitles(_ detail: TuneDetail) -> Self { text(detail, \.alternateTitles) }
    static func learnedOn(_ detail: TuneDetail) -> Self { text(detail, \.learnedOn) }
    /// The write fills a time signature the tune lacks, under the form's type rule.
    static func tuneType(_ detail: TuneDetail) -> Self { text(detail, \.tuneType) }

    /// One part's mode. An empty value takes the part's mode away, as the form's Remove does.
    static func partMode(_ part: Int, _ detail: TuneDetail) -> Self {
        let modes = values(detail).modes
        return Self(session: .text(modes.indices.contains(part) ? modes[part] : "")) { mode in
            { $0.setPartMode(mode.isEmpty ? nil : mode, part: part) }
        }
    }
}

extension AttributeEdit where Value == [String] {
    /// A list of names. A name still typed in `editor`'s field when the editor closes is added on
    /// a save and dropped on Escape.
    @MainActor
    private static func names(
        _ detail: TuneDetail, _ field: WritableKeyPath<TuneFormValues, [String]> & Sendable,
        editor: NameListEditorModel
    ) -> Self {
        Self(
            session: AttributeEditSession(
                stored: values(detail)[keyPath: field],
                willEnd: { names, saves in
                    if saves { editor.commitPending(names: &names) } else { editor.discardPending() }
                })
        ) { names in { $0[keyPath: field] = names } }
    }

    @MainActor
    static func composer(_ detail: TuneDetail, editor: NameListEditorModel) -> Self {
        names(detail, \.composerNames, editor: editor)
    }

    @MainActor
    static func learnedFrom(_ detail: TuneDetail, editor: NameListEditorModel) -> Self {
        names(detail, \.learnedFromNames, editor: editor)
    }
}

extension AttributeEdit where Value == KeyModes {
    /// Every write carries the key and the modes both, so two quick picks never undo each other.
    static func key(_ detail: TuneDetail) -> Self {
        Self(session: AttributeEditSession(stored: KeyModes(values(detail)), normalize: \.saved)) { keyModes in
            {
                $0.key = keyModes.key
                $0.modes = keyModes.modes
            }
        }
    }
}

extension AttributeEdit where Value == TuningValues {
    static func tuning(_ instrument: String, _ detail: TuneDetail) -> Self {
        Self(session: AttributeEditSession(stored: values(detail).tuning(instrument))) { entry in
            { $0.tunings[instrument] = entry }
        }
    }

    /// What picking a tuning does: saves it and stays open for the capo on an instrument that
    /// takes one, as the key's editor stays open for the modes; elsewhere saves and closes.
    static func choosing(
        _ tuning: String, instrument: String, in draft: TuningValues
    ) -> AttributeChoice<TuningValues> {
        var next = draft
        next.tuning = tuning
        return TuningRows.takesCapo(instrument) ? .stay(next) : .close(next)
    }
}

/// The key's editor value: the key and one mode per part, as the form's rows hold them.
struct KeyModes: Equatable, Sendable {
    var key: String
    var modes: [String]
    /// The stored modes this build does not know, which take part places too, so the add-part row
    /// counts them.
    var unknownModes: [String]

    init(key: String, modes: [String], unknownModes: [String] = []) {
        self.key = key
        self.modes = modes
        self.unknownModes = unknownModes
    }

    init(_ values: TuneFormValues) {
        self.init(
            key: values.key, modes: values.modes,
            unknownModes: values.storedModes.filter { !Vocabulary.modes.contains($0) })
    }

    /// As a save writes it: an empty mode row is only a part waiting for its mode.
    var saved: KeyModes {
        KeyModes(
            key: key.trimmingCharacters(in: .whitespacesAndNewlines), modes: modes.filter { !$0.isEmpty },
            unknownModes: unknownModes)
    }

    /// Values for the form's mode rows, which read only the modes.
    var rows: TuneFormValues {
        var values = TuneFormValues()
        values.key = key
        values.modes = modes
        values.storedModes = unknownModes
        return values
    }

    /// A key press saves at once and leaves the editor open for the modes.
    static func choosing(key: String, in draft: KeyModes) -> AttributeChoice<KeyModes> {
        choosing(KeyModes(key: key, modes: draft.modes, unknownModes: draft.unknownModes), in: draft)
    }

    /// A mode saves at once; a row added for the next part waits for its mode.
    static func choosing(modes: [String], in draft: KeyModes) -> AttributeChoice<KeyModes> {
        choosing(KeyModes(key: draft.key, modes: modes, unknownModes: draft.unknownModes), in: draft)
    }

    private static func choosing(_ next: KeyModes, in draft: KeyModes) -> AttributeChoice<KeyModes> {
        next.saved == draft.saved ? .draft(next) : .stay(next)
    }
}

extension AttributeID {
    /// How the attribute's editor sizes and scrolls, as its body needs.
    var editorLayout: AttributeEditorLayout {
        switch self {
        case .status, .key, .partMode, .timeSignature, .isCrooked: .choices
        case .learnedOn: CalendarDayEditor.layout
        case .tuning, .capo, .tuneType, .partStructure, .genre, .composer, .alternateTitles, .learnedFrom: .textField
        }
    }
}

extension View {
    /// Edits one of the tune's attributes in place with that attribute's editor, saving through `write`.
    ///
    /// - Parameters:
    ///   - label: The attribute's label: the sheet's title and the popover's accessible name.
    ///   - write: Applies a saved value. Bind it to the tune the editor opened for, so a save
    ///     that lands as the page swaps tunes still lands on that one.
    func attributeEditor(
        for id: AttributeID, detail: TuneDetail, isPresented: Binding<Bool>,
        anchor: PopoverAttachmentAnchor = .rect(.bounds),
        label: String, write: @escaping @MainActor (@escaping AttributePatch) -> Void
    ) -> some View {
        modifier(
            AttributeEditing(
                id: id, detail: detail, isPresented: isPresented, anchor: anchor, label: label, write: write))
    }
}

private struct AttributeEditing: ViewModifier {
    let id: AttributeID
    let detail: TuneDetail
    @Binding var isPresented: Bool
    let anchor: PopoverAttachmentAnchor
    let label: String
    let write: @MainActor (@escaping AttributePatch) -> Void

    @ViewBuilder func body(content: Content) -> some View {
        switch id {
        case .status, .isCrooked, .capo:
            // Status and Crooked open their menus, and a capo its tuning's, never an editor.
            content
        case .key:
            editing(content, .key(detail)) { controls in KeyEditor(controls: controls) }
        case .partMode(let part):
            editing(content, .partMode(part, detail)) { controls in PartModeEditor(part: part, controls: controls) }
        case .tuning(let instrument):
            editing(content, .tuning(instrument, detail)) { controls in
                TuningEditor(instrument: instrument, controls: controls)
            }
        case .tuneType:
            editing(content, .tuneType(detail)) { controls in
                SuggestionEditor(
                    label: TuneFieldLabels.tuneType, maxLength: Vocabulary.Limits.Tune.tuneType, controls: controls,
                    suggestions: .catalog { [genre = detail.tune.genre ?? ""] in
                        TuneSuggestions.types(genre: genre, tunes: $0.tunes)
                    })
            }
        case .timeSignature:
            editing(content, .timeSignature(detail)) { controls in TimeSignatureEditor(controls: controls) }
        case .partStructure:
            editing(content, .partStructure(detail)) { controls in
                SuggestionEditor(
                    label: TuneFieldLabels.partStructure, maxLength: Vocabulary.Limits.Tune.partStructure,
                    controls: controls, suggestions: .fixed(Vocabulary.partStructures), kind: .capitals)
            }
        case .genre:
            editing(content, .genre(detail)) { controls in
                SuggestionEditor(
                    label: TuneFieldLabels.genre, maxLength: Vocabulary.Limits.Tune.genre, controls: controls,
                    suggestions: .fixed(Vocabulary.genres))
            }
        case .composer:
            content.modifier(
                NameListEditing(
                    id: id, field: .composer, detail: detail, isPresented: $isPresented, anchor: anchor, label: label,
                    write: write))
        case .alternateTitles:
            editing(content, .alternateTitles(detail)) { controls in AlternateTitlesEditor(controls: controls) }
        case .learnedFrom:
            content.modifier(
                NameListEditing(
                    id: id, field: .learnedFrom, detail: detail, isPresented: $isPresented, anchor: anchor,
                    label: label,
                    write: write))
        case .learnedOn:
            editing(content, .learnedOn(detail)) { controls in
                CalendarDayEditor(day: controls.draft.wrappedValue) { controls.pick($0) }
            }
        }
    }

    private func editing<Value: Equatable & Sendable, Body: View>(
        _ content: Content, _ edit: AttributeEdit<Value>,
        @ViewBuilder body: @escaping (AttributeEditorControls<Value>) -> Body
    ) -> some View {
        let write = write
        return content.attributeEditor(
            isPresented: $isPresented, anchor: anchor, label: label, session: edit.session,
            layout: id.editorLayout, onCommit: { write(edit.patch($0)) },
            content: { controls in AttributeEditorStack { body(controls) } })
    }
}

/// Composer or Learned From, which owns the name editor's model for as long as the row shows, so
/// the session can add or drop a name still typed in its field as the editor closes.
private struct NameListEditing: ViewModifier {
    let id: AttributeID
    let field: NameListField
    let detail: TuneDetail
    @Binding var isPresented: Bool
    let anchor: PopoverAttachmentAnchor
    let label: String
    let write: @MainActor (@escaping AttributePatch) -> Void

    @Environment(\.analytics) private var analytics
    @State private var editor: NameListEditorModel

    init(
        id: AttributeID, field: NameListField, detail: TuneDetail, isPresented: Binding<Bool>,
        anchor: PopoverAttachmentAnchor, label: String, write: @escaping @MainActor (@escaping AttributePatch) -> Void
    ) {
        self.id = id
        self.field = field
        self.detail = detail
        _isPresented = isPresented
        self.anchor = anchor
        self.label = label
        self.write = write
        _editor = State(initialValue: .editing(field))
    }

    func body(content: Content) -> some View {
        let edit: AttributeEdit<[String]> =
            field == .composer ? .composer(detail, editor: editor) : .learnedFrom(detail, editor: editor)
        let write = write
        let analytics = analytics
        let field = field
        content.attributeEditor(
            isPresented: $isPresented, anchor: anchor, label: label, session: edit.session,
            layout: id.editorLayout, onCommit: { write(edit.patch($0)) },
            content: { controls in
                AttributeEditorStack {
                    NameListEditor(
                        label: label, names: controls.draft, model: editor,
                        onRenamed: { analytics.send(.nameRenamed(scope: $0, field: field)) })
                }
            })
    }
}

/// An editor body's layout: its rows stacked, wide enough for the key grid in a popover and as
/// wide as a sheet allows.
struct AttributeEditorStack<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(alignment: .leading, spacing: spacing(12)) {
            content
        }
        .environment(\.rowsOutsideForm, true)
        #if os(macOS)
            .frame(width: 320, alignment: .leading)
        #else
            .frame(minWidth: 0, idealWidth: 340, maxWidth: .infinity, alignment: .leading)
        #endif
    }
}

extension AttributeEditorControls where Value: Sendable {
    /// Carries out what a choice in the body does to the open editor.
    func apply(_ choice: AttributeChoice<Value>) {
        switch choice {
        case .draft(let next): draft.wrappedValue = next
        case .stay(let next): save(next)
        case .close(let next): pick(next)
        }
    }
}

private struct KeyEditor: View {
    let controls: AttributeEditorControls<KeyModes>

    var body: some View {
        let draft = controls.draft
        KeyChooser(
            key: Binding {
                draft.wrappedValue.key
            } set: {
                controls.apply(KeyModes.choosing(key: $0, in: draft.wrappedValue))
            }
        )
        .openingFocus(controls.firstField)
        ModeRows(
            values: Binding {
                draft.wrappedValue.rows
            } set: {
                controls.apply(KeyModes.choosing(modes: $0.modes, in: draft.wrappedValue))
            })
    }
}

/// One part's mode, from the modes the API knows. A pick saves and closes.
private struct PartModeEditor: View {
    let part: Int
    let controls: AttributeEditorControls<String>

    var body: some View {
        SuggestionPicker(
            TuneFieldLabels.partMode(part),
            value: Binding {
                controls.draft.wrappedValue
            } set: {
                controls.pick($0)
            },
            options: Vocabulary.modes, reportsRepicks: true
        )
        .openingFocus(controls.firstField)
    }
}

private struct TuningEditor: View {
    let instrument: String
    let controls: AttributeEditorControls<TuningValues>

    var body: some View {
        let draft = controls.draft
        TuningRows(
            instruments: [instrument],
            values: Binding {
                var values = TuneFormValues()
                values.tunings[instrument] = draft.wrappedValue
                return values
            } set: {
                draft.wrappedValue = $0.tuning(instrument)
            },
            focus: controls.firstField,
            onPickTuning: { instrument, tuning in
                controls.apply(AttributeEdit.choosing(tuning, instrument: instrument, in: draft.wrappedValue))
            }
        )
        .onSubmit { controls.done() }
    }
}

private struct TimeSignatureEditor: View {
    let controls: AttributeEditorControls<String>

    var body: some View {
        // Picking the value already chosen still closes the editor.
        SuggestionPicker(
            TuneFieldLabels.timeSignature,
            value: Binding {
                controls.draft.wrappedValue
            } set: {
                controls.pick($0)
            },
            options: Vocabulary.timeSignatures, reportsRepicks: true
        )
        .openingFocus(controls.firstField)
    }
}

/// The catalog's entries, joined as the form joins them, for the suggestions it offers.
struct AttributeCatalog: Sendable {
    var entries: [CatalogEntry] = []

    var tunes: [Tune] { entries.map(\.tune) }

    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "attribute-catalog")

    nonisolated static func read(_ db: Database) throws -> AttributeCatalog {
        AttributeCatalog(
            entries: CatalogSearch.entries(
                tunes: try Tune.filter(Tune.CodingKeys.deletedAt == nil).fetchAll(db),
                userTunes: try UserTune.filter(UserTune.CodingKeys.deletedAt == nil).fetchAll(db)))
    }

    /// Reads suggestions from `store` for an editor or menu that offers them. A failed read logs
    /// and yields `fallback`, so the suggestions fall back to the vocabulary's own.
    static func load<Value: Sendable>(
        from store: CrosstuneStore?, fallback: Value, _ read: @escaping @Sendable (Database) throws -> Value
    ) async -> Value {
        guard let store else { return fallback }
        do {
            return try await store.read(read)
        } catch is CancellationError {
            return fallback
        } catch {
            logger.warning("Could not read the catalog for suggestions: \(error)")
            return fallback
        }
    }

    /// The catalog from `store`, or an empty one when the read fails.
    static func load(from store: CrosstuneStore?) async -> AttributeCatalog {
        await load(from: store, fallback: AttributeCatalog(), read)
    }
}

/// An open vocabulary's editor: a field with suggestions, where a pick saves and closes and
/// Enter saves what was typed.
struct SuggestionEditor: View {
    enum Suggestions {
        case fixed([String])
        /// Drawn from the catalog, read once as the editor opens.
        case catalog((AttributeCatalog) -> [String])
    }

    let label: String
    let maxLength: Int
    let controls: AttributeEditorControls<String>
    let suggestions: Suggestions
    var kind: TextEntryKind = .name

    @Environment(\.store) private var store
    /// The catalog's suggestions, built once as the catalog arrives rather than on each
    /// keystroke's redraw.
    @State private var built: [String]?

    var body: some View {
        SuggestionField(
            label, value: controls.draft, suggestions: shown, maxLength: maxLength, focus: controls.firstField,
            kind: kind, onPick: { controls.pick($0) }
        )
        .onSubmit { controls.done() }
        .task {
            switch suggestions {
            case .fixed: return
            case .catalog(let build):
                built = build(await AttributeCatalog.load(from: store))
            }
        }
    }

    private var shown: [String] {
        switch suggestions {
        case .fixed(let list): list
        case .catalog(let build): built ?? build(AttributeCatalog())
        }
    }
}

private struct AlternateTitlesEditor: View {
    let controls: AttributeEditorControls<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(TuneFieldLabels.alternateTitles, text: controls.draft, prompt: Text(TuneFieldLabels.notSet))
                .contentMask()
                .textEntry(.name)
                #if os(macOS)
                    // The editor's title names the field, so it draws only its value.
                    .labelsHidden()
                    .textFieldStyle(.macField)
                #endif
                .focused(controls.firstField)
                .onSubmit { controls.done() }
            Text(TuneFieldLabels.detailsFooter)
                .font(.platform(.footnote))
                .foregroundStyle(.textSecondary)
        }
    }
}
