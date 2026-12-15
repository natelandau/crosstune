import CrosstuneDesign
import CrosstuneStore
import Observation
import SwiftUI

/// One row a tune picker shows.
public struct TunePickerRow: Identifiable, Equatable {
    public typealias State = PickerRowState

    public let entry: CatalogEntry
    public let state: State
    /// What a pick does, said before the row, such as "Add" or "Remove".
    let action: String
    let instruments: Set<String>

    public var id: String { entry.id }
    /// The row's spoken name. Built when read, so a long idle catalog spells out only the rows on
    /// screen.
    public var name: String { TunePickerText.openLabel(action, entry, instruments: instruments) }
    public var isTaken: Bool { state == .taken }
}

/// What a tune picker's search shows for the current query.
public struct TunePickerResults: Equatable {
    public let rows: [TunePickerRow]
    public let outcome: SearchOutcome

    public var matches: [CatalogEntry] { rows.map(\.entry) }

    /// `No tune called "query"`, when nothing carries the typed title.
    public var noTuneCalled: String? {
        guard rows.isEmpty, case .create(let title, false, _) = outcome else { return nil }
        return CatalogScreen.noTuneCalled(title)
    }
}

/// What Return in a tune picker's search did, or asks the sheet to do.
public enum TunePickerSubmit: Equatable {
    case nothing
    /// The only match was picked.
    case picked
    case create(title: String)
    case dismissKeyboard
}

/// The state behind a ``TunePicker``: a search over the whole catalog, archived tunes included,
/// and what a pick, a create, or Return does with it.
@MainActor
protocol TunePickerSource: PickerSource {
    var isIdle: Bool { get }
    /// Nil until the catalog is read.
    var results: TunePickerResults? { get }
    /// The whole catalog A to Z while the search is empty; empty once something is typed.
    var idleResults: [TunePickerRow]? { get }
    var instruments: Set<String> { get }
    /// Whether the idle picker has nothing to list, so the sheet says what it is for.
    var showsHint: Bool { get }
    func pick(_ entry: CatalogEntry) async
    func create(_ title: String) async
    func submit() async -> TunePickerSubmit
}

extension TunePickerSource {
    /// Shows the catalog hint only while the search is empty and the picker has nothing to list.
    var hint: String? { isIdle && showsHint ? TunePickerText.hint : nil }

    /// Return as the sheet runs it: a create by the typed title starts behind the sheet, which
    /// answers it as it does a pick.
    func submitSearch() async -> PickerSubmit {
        switch await submit() {
        case .nothing: return .nothing
        case .picked: return .picked
        case .create(let title):
            Task { await create(title) }
            return .created
        case .dismissKeyboard: return .dismissKeyboard
        }
    }
}

/// Finds a tune in the catalog: a search over every tune A to Z, narrowed as the musician types,
/// with an offer to create a tune by the typed title. Every picker of tunes draws this, so they
/// look and search alike. A `.many` picker stays open for the next pick; a `.one` picker closes
/// on its pick. `header` shows above the results, for actions on the current choice.
struct TunePicker<Model: TunePickerSource, Header: View>: View {
    let title: String
    let selection: PickerSelection
    let model: Model?
    let header: Header

    init(title: String, selection: PickerSelection, model: Model?, @ViewBuilder header: () -> Header) {
        self.title = title
        self.selection = selection
        self.model = model
        self.header = header()
    }

    var body: some View {
        PickerSheet(
            title: title, searchPrompt: CatalogScreen.searchPrompt, selection: selection, model: model,
            header: { header },
            content: { model, action in TunePickerRows(selection: selection, model: model, action: action) })
    }
}

extension TunePicker where Header == EmptyView {
    init(title: String, selection: PickerSelection, model: Model?) {
        self.init(title: title, selection: selection, model: model) { EmptyView() }
    }
}

/// The words every tune picker shows.
enum TunePickerText {
    static let hint = "Search the catalog to add tunes."

    /// A row as VoiceOver reads it: the action, then the whole row, so two tunes with one title
    /// still sound apart.
    static func openLabel(_ action: String, _ entry: CatalogEntry, instruments: Set<String>) -> String {
        let row = TuneRowText(tune: entry.tune, userTune: entry.userTune, instruments: instruments)
        return "\(action) \(row.accessibilityLabel(position: nil))"
    }
}

/// The tune picker's rows: the catalog while the search is empty, then the matches, the note
/// when no tune has the typed title, and the row that creates it.
private struct TunePickerRows<Model: TunePickerSource>: View {
    let selection: PickerSelection
    let model: Model
    let action: PickerRowAction

    /// A picker that adds several tunes leaves out each row's status, so its +/check is the
    /// row's only glyph.
    private var showsStatus: Bool { selection == .one }

    var body: some View {
        if model.isIdle {
            ForEach(model.idleResults ?? []) { tuneRow($0) }
        } else if let results = model.results {
            ForEach(results.rows) { tuneRow($0) }
            if let note = results.noTuneCalled {
                #if os(macOS)
                    Text(note)
                        .contentMask()
                        .font(MacStyle.secondary)
                        .foregroundStyle(Palette.textSecondary)
                        .padding(.horizontal, MacRowStyle.labelInset)
                        .padding(.vertical, 4)
                #else
                    Text(note)
                        .contentMask()
                        .font(.platform(.footnote))
                        .foregroundStyle(.textSecondary)
                #endif
            }
            if let label = results.outcome.addTypedTitleLabel, let title = results.outcome.title {
                #if os(macOS)
                    Button {
                        create(title)
                    } label: {
                        HStack(spacing: 8) {
                            MacPickGlyph(kind: .add)
                            Text(label)
                                .contentMask()
                        }
                    }
                    .buttonStyle(.macRow)
                #else
                    AddTypedTitleRow(label: label) { create(title) }
                #endif
            }
        }
    }

    private func tuneRow(_ row: TunePickerRow) -> some View {
        PickerRow(
            name: row.name, state: row.state, selection: selection, action: action,
            work: { await model.pick(row.entry) },
            label: {
                TuneRow(
                    tune: row.entry.tune, userTune: row.entry.userTune, instruments: model.instruments,
                    showsStatus: showsStatus)
            })
    }

    /// A `.many` picker creates and stays, since a musician often adds several tunes to a set
    /// list in a row; a `.one` picker closes on it as on a pick. Only a toggle plays the haptic.
    private func create(_ title: String) {
        action(playsHaptic: false) { await model.create(title) }
    }
}
