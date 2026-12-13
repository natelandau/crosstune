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
    /// A tuning name, or nil for None. The capo stays.
    case tuning(instrument: String, String?)
    /// A fret, or nil for None. The tuning stays.
    case capo(instrument: String, Int64?)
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
        case .tuning(let instrument, let tuning):
            return { $0.tunings[instrument, default: TuningValues()].tuning = tuning ?? "" }
        case .capo(let instrument, let fret):
            return { $0.tunings[instrument, default: TuningValues()].capo = fret }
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
        case .tuning(let instrument, let tuning): values.tuning(instrument).tuning == tuning ?? ""
        case .capo(let instrument, let fret): values.tuning(instrument).capo == fret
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

/// Which menu a property button or a Details row opens.
enum PropertyMenuKind: Hashable, Sendable {
    case status
    case tuning(String)
    case tuneType
    case timeSignature
    case genre
    case partMode(Int)
    case partStructure
    case crooked

    /// The menu a Details row opens, or nil for a row that opens its editor.
    init?(row id: AttributeID) {
        switch id {
        case .status: self = .status
        case .tuning(let instrument), .capo(let instrument): self = .tuning(instrument)
        case .tuneType: self = .tuneType
        case .timeSignature: self = .timeSignature
        case .genre: self = .genre
        case .partMode(let part): self = .partMode(part)
        case .partStructure: self = .partStructure
        case .isCrooked: self = .crooked
        case .key, .composer, .alternateTitles, .learnedFrom, .learnedOn:
            return nil
        }
    }
}

/// A property menu's items. A pick saves through `write` at once; an Other item opens the
/// field's editor through `openEditor`.
struct PropertyMenuItems: View {
    let kind: PropertyMenuKind
    let values: TuneFormValues
    /// The type menu's types, in the editor's order.
    let types: [String]
    let write: @MainActor (@escaping AttributePatch) -> Void
    let openEditor: (AttributeID) -> Void
    let onPick: () -> Void

    /// The menu's checkable items in order, None first where the field can be emptied. The
    /// crooked menu holds a switch instead, and the tuning menu's capo items sit in their own
    /// submenu.
    nonisolated static func choices(_ kind: PropertyMenuKind, types: [String]) -> [PropertyMenuChoice] {
        switch kind {
        case .status:
            StatusField.segments.map { PropertyMenuChoice(label: $0.label, pick: .status($0.value)) }
        case .tuning(let instrument):
            [PropertyMenuChoice(label: PropertyMenuCopy.none, pick: .tuning(instrument: instrument, nil))]
                + (Vocabulary.tuningSuggestions[instrument] ?? []).map {
                    PropertyMenuChoice(label: $0, pick: .tuning(instrument: instrument, $0))
                }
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

    /// Whether the tuning menu holds the Capo submenu. A capo stored on an instrument that takes
    /// none still shows, so its row can clear it.
    static func offersCapo(_ instrument: String, _ values: TuneFormValues) -> Bool {
        Vocabulary.capoInstruments.contains(instrument) || values.tuning(instrument).capo != nil
    }

    /// The Capo submenu's items, None first. Only None on an instrument that takes no capo, as a
    /// save drops any fret there.
    nonisolated static func capoChoices(_ instrument: String) -> [PropertyMenuChoice] {
        let none = PropertyMenuChoice(label: PropertyMenuCopy.none, pick: .capo(instrument: instrument, nil))
        guard Vocabulary.capoInstruments.contains(instrument) else { return [none] }
        return [none]
            + Vocabulary.capoFrets.map { PropertyMenuChoice(label: "\($0)", pick: .capo(instrument: instrument, $0)) }
    }

    var body: some View {
        ForEach(Self.choices(kind, types: types)) { item in
            choice(item.label, item.pick)
        }
        switch kind {
        case .status, .timeSignature, .partMode:
            EmptyView()
        case .tuning(let instrument):
            Button(PropertyMenuCopy.otherTuning) { openEditor(.tuning(instrument)) }
            if Self.offersCapo(instrument, values) {
                Divider()
                Menu(PropertyMenuCopy.capo) {
                    ForEach(Self.capoChoices(instrument)) { item in
                        choice(item.label, item.pick)
                    }
                }
            }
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

    /// A toggle, so the check reads as the choice's state rather than as an icon.
    private func choice(_ label: String, _ pick: PropertyPick) -> some View {
        Toggle(
            label,
            isOn: Binding {
                pick.isCurrent(in: values)
            } set: { _ in
                save(pick)
            })
    }

    private func save(_ pick: PropertyPick) {
        guard let patch = pick.patch(over: values) else { return }
        onPick()
        write(patch)
    }
}

/// Opens a property menu on `label`, and anchors the editor an Other item opens on it. VoiceOver
/// reads it as `name` and `value`. Holds the type menu's types, read from the catalog as the
/// editor reads them.
struct TunePropertyMenu<Label: View>: View {
    enum Style {
        /// A capsule under the title.
        case button
        /// A Details row.
        case row
    }

    let kind: PropertyMenuKind
    let detail: TuneDetail
    let style: Style
    /// The field's name, which VoiceOver reads as the menu's label.
    let name: String
    /// The field's value, nil while the tune holds none.
    let value: String?
    let write: @MainActor (@escaping AttributePatch) -> Void
    @ViewBuilder let label: Label

    @Environment(\.store) private var store
    @State private var editing: AttributeID?
    @State private var catalogTypes: [String] = []
    @State private var picks = 0

    var body: some View {
        menu
            .background {
                if let editing {
                    Color.clear
                        .attributeEditor(
                            for: editing, detail: detail, isPresented: .presenting(editing, in: $editing),
                            label: editing.label, write: write)
                }
            }
            .sensoryFeedback(.selection, trigger: picks)
            .accessibilityLabel(name)
            .accessibilityValue(value ?? TuneFieldLabels.notSet)
            .task(id: kind) {
                guard kind == .tuneType else { return }
                catalogTypes = TuneSuggestions.catalogTypes(await AttributeCatalog.load(from: store).tunes)
            }
    }

    @ViewBuilder private var menu: some View {
        let types =
            kind == .tuneType ? TuneSuggestions.types(genre: detail.tune.genre ?? "", catalogTypes: catalogTypes) : []
        let items = PropertyMenuItems(
            kind: kind, values: TuneFormValues(tune: detail.tune, userTune: detail.userTune), types: types,
            write: write, openEditor: { editing = $0 }, onPick: { picks += 1 })
        switch style {
        case .button:
            PropertyMenu {
                items
            } label: {
                label
            }
        case .row:
            LabelMenu(ring: .rounded) {
                items
            } label: {
                label
            }
        }
    }
}
