import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import SwiftUI

/// The words the property menus show, under a tune's title and in Details.
enum PropertyMenuCopy {
    /// The first item of each menu and of the form's capo picker, which clears the value.
    static let none = "None"
    static let otherTuning = "Other Tuning…"
    static let otherType = "Other Type…"
    static let otherParts = "Other Parts…"
    static let otherGenre = "Other Genre…"
    /// The tuning menu's submenu of frets, on an instrument that takes a capo.
    static let capo = "Capo"
}

/// One choice from a property menu, and the value it saves.
enum PropertyPick: Hashable, Sendable {
    case status(String)
    case tuneType(String?)
    case timeSignature(String?)
    case genre(String?)
    /// One part's mode, by the part's place among the tune's modes, or nil for None, which takes
    /// the part's mode away.
    case partMode(part: Int, String?)
    case partStructure(String?)
    case crooked(Bool)

    /// The write the pick makes, or nil when `values` already holds it, so a pick of the checked
    /// item writes nothing. The write changes only the picked field of the values it lands on,
    /// so two quick picks never undo each other.
    func patch(over values: TuneFormValues) -> AttributePatch? {
        guard !isCurrent(in: values) else { return nil }
        switch self {
        case .status(let status):
            return { $0.status = status }
        case .tuneType(let type):
            return { $0.tuneType = type ?? "" }
        case .timeSignature(let signature):
            guard let signature else { return { $0.clearTimeSignature() } }
            return { $0.timeSignature = signature }
        case .genre(let genre):
            return { $0.genre = genre ?? "" }
        case .partMode(let part, let mode):
            return { $0.setPartMode(mode, part: part) }
        case .partStructure(let parts):
            return { $0.partStructure = parts ?? "" }
        case .crooked(let isCrooked):
            return { $0.isCrooked = isCrooked }
        }
    }

    /// Whether `values` already holds the pick, which the menu shows as a check. None is checked
    /// while the field is empty; a stored value the menu does not list checks nothing.
    func isCurrent(in values: TuneFormValues) -> Bool {
        switch self {
        case .status(let status): StatusField.chosen(values.status) == status
        case .tuneType(let type): values.tuneType == type ?? ""
        case .timeSignature(nil): values.hasNoTimeSignature
        case .timeSignature(let signature?): values.timeSignature == signature
        case .genre(let genre): values.genre == genre ?? ""
        case .partMode(let part, let mode):
            (values.modes.indices.contains(part) ? values.modes[part] : "") == mode ?? ""
        case .partStructure(let parts): values.partStructure == parts ?? ""
        case .crooked(let isCrooked): values.isCrooked == isCrooked
        }
    }
}

/// One checkable item of a property menu: its words and the value picking it saves.
struct PropertyMenuChoice: Hashable, Sendable, Identifiable {
    let label: String
    let pick: PropertyPick

    /// The value it saves, never its words, which a type named "None" shares with the clearing
    /// None.
    var id: PropertyPick { pick }
}

/// A field whose menu ``PropertyMenuItems`` holds.
enum PropertyMenuField: Hashable, Sendable {
    case status
    case tuneType
    case timeSignature
    case genre
    case partMode(Int)
    case partStructure
    case crooked
}

/// Which menu a property button or a Details row opens.
enum PropertyMenuKind: Hashable, Sendable {
    case field(PropertyMenuField)
    /// One instrument's tuning and capo.
    case tuning(String)

    /// The menu a Details row opens, or nil for a row that opens its editor.
    init?(row id: AttributeID) {
        switch id {
        case .status: self = .field(.status)
        case .tuning(let instrument), .capo(let instrument): self = .tuning(instrument)
        case .tuneType: self = .field(.tuneType)
        case .timeSignature: self = .field(.timeSignature)
        case .genre: self = .field(.genre)
        case .partMode(let part): self = .field(.partMode(part))
        case .partStructure: self = .field(.partStructure)
        case .isCrooked: self = .field(.crooked)
        case .key, .composer, .alternateTitles, .learnedFrom, .learnedOn:
            return nil
        }
    }
}

/// A property menu's items. A pick saves through `write` at once; an Other item opens the
/// field's editor through `openEditor`.
struct PropertyMenuItems: View {
    let field: PropertyMenuField
    let values: TuneFormValues
    /// The type menu's types, in the editor's order.
    let types: [String]
    let write: @MainActor (@escaping AttributePatch) -> Void
    let openEditor: (AttributeID) -> Void
    let onPick: () -> Void

    /// The menu's checkable items in order, None first where the field can be emptied. The
    /// crooked menu holds a switch instead.
    nonisolated static func choices(_ field: PropertyMenuField, types: [String]) -> [PropertyMenuChoice] {
        switch field {
        case .status:
            StatusField.segments.map { PropertyMenuChoice(label: $0.label, pick: .status($0.value)) }
        case .tuneType:
            [PropertyMenuChoice(label: PropertyMenuCopy.none, pick: .tuneType(nil))]
                + types.map { PropertyMenuChoice(label: $0, pick: .tuneType($0)) }
        case .timeSignature:
            [PropertyMenuChoice(label: PropertyMenuCopy.none, pick: .timeSignature(nil))]
                + Vocabulary.timeSignatures.map { PropertyMenuChoice(label: $0, pick: .timeSignature($0)) }
        case .genre:
            [PropertyMenuChoice(label: PropertyMenuCopy.none, pick: .genre(nil))]
                + Vocabulary.genres.map { PropertyMenuChoice(label: $0, pick: .genre($0)) }
        case .partMode(let part):
            [PropertyMenuChoice(label: PropertyMenuCopy.none, pick: .partMode(part: part, nil))]
                + Vocabulary.modes.map { PropertyMenuChoice(label: $0, pick: .partMode(part: part, $0)) }
        case .partStructure:
            [PropertyMenuChoice(label: PropertyMenuCopy.none, pick: .partStructure(nil))]
                + Vocabulary.partStructures.map { PropertyMenuChoice(label: $0, pick: .partStructure($0)) }
        case .crooked:
            []
        }
    }

    var body: some View {
        ForEach(Self.choices(field, types: types)) { item in
            choice(item.label, item.pick)
        }
        switch field {
        case .status, .timeSignature, .partMode:
            EmptyView()
        case .tuneType:
            Button(PropertyMenuCopy.otherType) { openEditor(.tuneType) }
        case .genre:
            Button(PropertyMenuCopy.otherGenre) { openEditor(.genre) }
        case .partStructure:
            Button(PropertyMenuCopy.otherParts) { openEditor(.partStructure) }
        case .crooked:
            Toggle(
                TuneFieldLabels.isCrooked,
                isOn: Binding {
                    values.isCrooked
                } set: { isCrooked in
                    save(.crooked(isCrooked))
                })
        }
    }

    private func choice(_ label: String, _ pick: PropertyPick) -> some View {
        PropertyMenuToggle(label: label, isOn: pick.isCurrent(in: values)) { save(pick) }
    }

    private func save(_ pick: PropertyPick) {
        guard let patch = pick.patch(over: values) else { return }
        onPick()
        write(patch)
    }
}

/// How a property menu's label draws.
enum PropertyMenuStyle {
    /// A capsule under the title.
    case button
    /// A Details row.
    case row
}

/// A property menu on `label`. The editor an Other item opens is anchored on the label through
/// `editor`, and each change of `picks` plays the selection feedback. VoiceOver reads it as `name`
/// and `value`.
struct PropertyMenuControl<Items: View, Editor: View, Label: View>: View {
    let style: PropertyMenuStyle
    /// The field's name, which VoiceOver reads as the menu's label.
    let name: String
    /// The field's value, nil while it holds none.
    let value: String?
    let picks: Int
    @ViewBuilder let items: () -> Items
    @ViewBuilder let editor: () -> Editor
    @ViewBuilder let label: () -> Label

    var body: some View {
        Group {
            switch style {
            case .button:
                PropertyMenu {
                    items()
                } label: {
                    label()
                }
            case .row:
                LabelMenu(ring: .rounded) {
                    items()
                } label: {
                    label()
                }
            }
        }
        .background { editor() }
        .sensoryFeedback(.selection, trigger: picks)
        .accessibilityLabel(name)
        .accessibilityValue(value ?? TuneFieldLabels.notSet)
    }
}

/// Opens one of a tune's property menus on `label`, with the editor an Other item opens.
struct TunePropertyMenu<Label: View>: View {
    let kind: PropertyMenuKind
    let detail: TuneDetail
    let style: PropertyMenuStyle
    /// The field's name, which VoiceOver reads as the menu's label.
    let name: String
    /// The field's value, nil while the tune holds none.
    let value: String?
    let write: @MainActor (@escaping AttributePatch) -> Void
    @ViewBuilder let label: Label

    var body: some View {
        switch kind {
        case .tuning(let instrument):
            TuningMenu(
                instrument: instrument, played: detail.instruments, tunings: detail.tune.tunings, style: style,
                name: name, value: value,
                write: writeTuning
            ) {
                label
            }
        case .field(let field):
            TuneFieldMenu(field: field, detail: detail, style: style, name: name, value: value, write: write) {
                label
            }
        }
    }

    private func writeTuning(_ change: TuningChange) {
        write { $0.apply(change) }
    }
}

/// The menu of a field other than a tuning. Holds the type menu's types, read from the catalog as
/// the editor reads them.
private struct TuneFieldMenu<Label: View>: View {
    let field: PropertyMenuField
    let detail: TuneDetail
    let style: PropertyMenuStyle
    let name: String
    let value: String?
    let write: @MainActor (@escaping AttributePatch) -> Void
    @ViewBuilder let label: Label

    @Environment(\.store) private var store
    @State private var editing: AttributeID?
    @State private var catalogTypes: [String] = []
    @State private var picks = 0

    var body: some View {
        let types =
            field == .tuneType ? TuneSuggestions.types(genre: detail.tune.genre ?? "", catalogTypes: catalogTypes) : []
        PropertyMenuControl(style: style, name: name, value: value, picks: picks) {
            PropertyMenuItems(
                field: field, values: TuneFormValues(tune: detail.tune, userTune: detail.userTune), types: types,
                write: write, openEditor: { editing = $0 }, onPick: { picks += 1 })
        } editor: {
            if let editing {
                Color.clear
                    .attributeEditor(
                        for: editing, detail: detail, isPresented: .presenting(editing, in: $editing),
                        label: editing.label(played: detail.instruments), write: write)
            }
        } label: {
            label
        }
        .task(id: field) {
            guard field == .tuneType else { return }
            catalogTypes = TuneSuggestions.catalogTypes(await AttributeCatalog.load(from: store).tunes)
        }
    }
}
