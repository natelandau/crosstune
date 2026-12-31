import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary
import SwiftUI

extension TuningValues {
    /// The instrument's entry in a stored tunings map, empty where the map holds none.
    init(_ tunings: JSONObject, instrument: String) {
        let entry = tuningEntry(tunings, instrument: instrument)
        self.init(tuning: entry.tuning ?? "", capo: entry.capo)
    }

    /// The change that saves this edit of `stored`, with the tuning trimmed. A part left as it was
    /// in `stored` is kept, so a value that syncs in while the editor is open is never written over.
    func change(from stored: TuningValues, instrument: String) -> TuningChange {
        let name = tuning.nilIfBlank
        return TuningChange(
            instrument: instrument,
            tuning: name == stored.tuning.nilIfBlank ? .keep : .value(name),
            capo: capo == stored.capo ? .keep : .value(capo))
    }
}

extension TuneFormValues {
    /// Applies the change's fields to its instrument, leaving the others as they are.
    mutating func apply(_ change: TuningChange) {
        var entry = tuning(change.instrument)
        if case .value(let tuning) = change.tuning { entry.tuning = tuning ?? "" }
        if case .value(let capo) = change.capo { entry.capo = capo }
        tunings[change.instrument] = entry
    }
}

/// One checkable item of a menu. A toggle, so the check reads as the choice's state rather than
/// as an icon.
struct PropertyMenuToggle: View {
    let label: String
    let isOn: Bool
    let pick: () -> Void

    var body: some View {
        Toggle(
            label,
            isOn: Binding {
                isOn
            } set: { _ in
                pick()
            })
    }
}

/// One choice from a tuning menu, and the value it saves.
enum TuningPick: Hashable, Sendable {
    /// A tuning name, or nil for None. The capo stays.
    case tuning(instrument: String, String?)
    /// A fret, or nil for None. The tuning stays.
    case capo(instrument: String, Int64?)

    /// Whether `tunings` already holds the pick, which the menu shows as a check. None is checked
    /// while the field is empty; a stored value the menu does not list checks nothing.
    func isCurrent(in tunings: JSONObject) -> Bool {
        switch self {
        case .tuning(let instrument, let tuning):
            tuningEntry(tunings, instrument: instrument).tuning ?? "" == tuning ?? ""
        case .capo(let instrument, let fret):
            tuningEntry(tunings, instrument: instrument).capo == fret
        }
    }

    /// The edit the pick makes, or nil for the checked item, so a pick of it writes nothing. The
    /// edit changes only the picked field, so two quick picks never undo each other.
    func change(over tunings: JSONObject) -> TuningChange? {
        guard !isCurrent(in: tunings) else { return nil }
        return switch self {
        case .tuning(let instrument, let tuning): TuningChange(instrument: instrument, tuning: .value(tuning))
        case .capo(let instrument, let fret): TuningChange(instrument: instrument, capo: .value(fret))
        }
    }
}

/// One checkable item of a tuning menu: its words and the value picking it saves.
struct TuningMenuChoice: Hashable, Sendable, Identifiable {
    let label: String
    let pick: TuningPick

    var id: TuningPick { pick }
}

/// A tuning menu's items, for a tune or a recording: None and the instrument's tunings, Other
/// Tuning…, and the Capo submenu.
struct TuningMenuItems: View {
    let instrument: String
    let tunings: JSONObject
    let write: @MainActor (TuningChange) -> Void
    let openEditor: @MainActor () -> Void

    /// The tuning items in order, None first.
    nonisolated static func choices(_ instrument: String) -> [TuningMenuChoice] {
        [TuningMenuChoice(label: PropertyMenuCopy.none, pick: .tuning(instrument: instrument, nil))]
            + (Vocabulary.tuningSuggestions[instrument] ?? []).map {
                TuningMenuChoice(label: $0, pick: .tuning(instrument: instrument, $0))
            }
    }

    /// The Capo submenu's items, None first. Only None on an instrument that takes no capo, as a
    /// save drops any fret there.
    nonisolated static func capoChoices(_ instrument: String) -> [TuningMenuChoice] {
        let none = TuningMenuChoice(label: PropertyMenuCopy.none, pick: .capo(instrument: instrument, nil))
        guard Vocabulary.capoInstruments.contains(instrument) else { return [none] }
        return [none]
            + Vocabulary.capoFrets.map { TuningMenuChoice(label: "\($0)", pick: .capo(instrument: instrument, $0)) }
    }

    /// Whether the menu holds the Capo submenu. A capo stored on an instrument that takes none
    /// still shows, so its row can clear it.
    nonisolated static func offersCapo(_ instrument: String, capo: Int64?) -> Bool {
        Vocabulary.capoInstruments.contains(instrument) || capo != nil
    }

    var body: some View {
        ForEach(Self.choices(instrument)) { item in
            toggle(item)
        }
        Button(PropertyMenuCopy.otherTuning) { openEditor() }
        if Self.offersCapo(instrument, capo: tuningEntry(tunings, instrument: instrument).capo) {
            Divider()
            Menu(PropertyMenuCopy.capo) {
                ForEach(Self.capoChoices(instrument)) { item in
                    toggle(item)
                }
            }
        }
    }

    private func toggle(_ item: TuningMenuChoice) -> some View {
        PropertyMenuToggle(label: item.label, isOn: item.pick.isCurrent(in: tunings)) {
            guard let change = item.pick.change(over: tunings) else { return }
            write(change)
        }
    }
}

/// One instrument's tuning menu on `label`, for a tune or a recording, with the editor Other
/// Tuning… opens. A pick or a closed editor saves through `write`.
struct TuningMenu<Label: View>: View {
    let instrument: String
    /// Every instrument the musician plays, which decides how the editor names this one.
    let played: Set<String>
    let tunings: JSONObject
    let style: PropertyMenuStyle
    /// The row's or button's name, which VoiceOver reads as the menu's label.
    let name: String
    /// The value the label shows, nil while there is none.
    let value: String?
    /// The task's value is true when the change is stored.
    let write: @MainActor (TuningChange) -> Task<Bool, Never>
    @ViewBuilder let label: Label

    @State private var editing = false
    @State private var picks = 0

    var body: some View {
        PropertyMenuControl(style: style, name: name, value: value, picks: picks) {
            TuningMenuItems(
                instrument: instrument, tunings: tunings,
                write: { change in
                    picks += 1
                    _ = write(change)
                },
                openEditor: { editing = true })
        } editor: {
            if editing {
                Color.clear
                    .attributeEditor(
                        isPresented: $editing, label: TuneFieldLabels.tuning(instrument, played: played),
                        session: AttributeEditSession(stored: TuningValues(tunings, instrument: instrument)),
                        onCommit: { [instrument, write] in
                            await write($0.change(from: $1, instrument: instrument)).value
                        },
                        content: { controls in
                            AttributeEditorStack {
                                TuningEditor(instrument: instrument, played: played, controls: controls)
                            }
                        })
            }
        } label: {
            label
        }
    }
}

/// The Other Tuning… editor, for a tune or a recording: a field with the instrument's tunings as
/// suggestions, and the capo on an instrument that takes one.
struct TuningEditor: View {
    let instrument: String
    /// Every instrument the musician plays, which decides how the rows name this one.
    let played: Set<String>
    let controls: AttributeEditorControls<TuningValues>

    var body: some View {
        let draft = controls.draft
        TuningRows(
            instruments: [instrument],
            played: played,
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
