import CrosstuneDesign
import Observation
import SwiftUI

/// Whether a picker adds several items in one visit or picks one and closes.
enum PickerSelection {
    case many
    case one
}

/// What Return in a picker's search did, so the sheet refocuses, plays the haptic, or closes.
enum PickerSubmit: Equatable {
    case nothing
    /// The only match was picked.
    case picked
    /// The picker started making a new item from the typed search.
    case created
    /// Return opened a question about the only match, so the sheet leaves focus to the question.
    case asked
    case dismissKeyboard
}

/// How a picker row shows its item.
public enum PickerRowState: Equatable {
    case open
    /// Already where the picker puts items: shown with a check, and a pick takes it back out.
    case taken
    /// A single picker's current choice.
    case chosen
}

/// The state behind a ``PickerSheet``: the search, the last failure, the hint, and what Return
/// does.
@MainActor
protocol PickerSource: AnyObject, Observable {
    var query: String { get set }
    /// The last pick's failure while the sheet is open.
    var failure: String? { get }
    /// Says what the picker is for when it has nothing to list; nil shows no hint.
    var hint: String? { get }
    /// Runs Return in the search field and says how the sheet follows it.
    func submitSearch() async -> PickerSubmit
}

/// The words every picker sheet shows.
enum PickerText {
    static let done = "Done"
}

/// Runs a row's pick through the sheet, so every picker answers a pick alike: a `.many` picker
/// plays its haptic on iPhone and iPad and keeps the search focused on the Mac; a `.one` picker
/// closes. Handed to a ``PickerSheet``'s content for its rows to call.
struct PickerRowAction {
    fileprivate let perform: @MainActor (_ playsHaptic: Bool, _ work: @escaping @MainActor () async -> Void) -> Void
    fileprivate let refocus: @MainActor () -> Void

    /// Picks with the sheet's response, then runs `work`. Pass `playsHaptic: false` for a press
    /// that makes something rather than toggling a row, which plays no haptic.
    @MainActor
    func callAsFunction(playsHaptic: Bool = true, _ work: @escaping @MainActor () async -> Void) {
        perform(playsHaptic, work)
    }

    /// Gives the search its focus back as a pick would, with no pick and no haptic, for a row
    /// whose question closed without picking.
    @MainActor
    func refocusSearch() {
        refocus()
    }
}

/// A picker's sheet: the title, Done, the search field and its focus, the failure line, the hint,
/// and the haptic, with the rows the content draws. Every picker draws this, so they look, search,
/// and pick alike. A `.many` picker stays open for the next pick; a `.one` picker closes on its
/// pick. `header` shows above the rows, for actions on the current choice.
struct PickerSheet<Model: PickerSource, Header: View, Content: View, Question: ViewModifier>: View {
    let title: String
    let searchPrompt: String
    let selection: PickerSelection
    let model: Model?
    let header: Header
    let content: (Model, PickerRowAction) -> Content
    let question: (Model, PickerRowAction) -> Question

    /// - Parameters:
    ///   - content: The rows, handed the model and the action each row's pick runs through.
    ///   - question: Attaches a question the rows ask, such as an alert, once for the whole sheet
    ///     rather than once per row, handed what `content` is.
    init(
        title: String, searchPrompt: String, selection: PickerSelection, model: Model?,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: @escaping (Model, PickerRowAction) -> Content,
        question: @escaping (Model, PickerRowAction) -> Question
    ) {
        self.title = title
        self.searchPrompt = searchPrompt
        self.selection = selection
        self.model = model
        self.header = header()
        self.content = content
        self.question = question
    }

    var body: some View {
        #if os(macOS)
            if let model {
                PickerSheetContent(
                    title: title, searchPrompt: searchPrompt, selection: selection, model: model, header: header,
                    content: content, question: question)
            } else {
                Color.clear.macSheetFrame(.picker)
            }
        #else
            NavigationStack {
                Group {
                    if let model {
                        PickerSheetContent(
                            title: title, searchPrompt: searchPrompt, selection: selection, model: model,
                            header: header, content: content, question: question)
                    } else {
                        Color.clear
                    }
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
            }
        #endif
    }
}

extension PickerSheet where Question == EmptyModifier {
    init(
        title: String, searchPrompt: String, selection: PickerSelection, model: Model?,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: @escaping (Model, PickerRowAction) -> Content
    ) {
        self.init(
            title: title, searchPrompt: searchPrompt, selection: selection, model: model, header: header,
            content: content, question: { _, _ in EmptyModifier() })
    }
}

extension PickerSheet where Header == EmptyView {
    init(
        title: String, searchPrompt: String, selection: PickerSelection, model: Model?,
        @ViewBuilder content: @escaping (Model, PickerRowAction) -> Content,
        question: @escaping (Model, PickerRowAction) -> Question
    ) {
        self.init(
            title: title, searchPrompt: searchPrompt, selection: selection, model: model, header: { EmptyView() },
            content: content, question: question)
    }
}

extension PickerSheet where Header == EmptyView, Question == EmptyModifier {
    init(
        title: String, searchPrompt: String, selection: PickerSelection, model: Model?,
        @ViewBuilder content: @escaping (Model, PickerRowAction) -> Content
    ) {
        self.init(
            title: title, searchPrompt: searchPrompt, selection: selection, model: model, header: { EmptyView() },
            content: content, question: { _, _ in EmptyModifier() })
    }
}

private struct PickerSheetContent<Model: PickerSource, Header: View, Content: View, Question: ViewModifier>: View {
    let title: String
    let searchPrompt: String
    let selection: PickerSelection
    @Bindable var model: Model
    let header: Header
    let content: (Model, PickerRowAction) -> Content
    let question: (Model, PickerRowAction) -> Question

    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused: Bool
    #if !os(macOS)
        /// Counts presses that add or remove, so each one plays its haptic as the finger lands
        /// rather than when the write does.
        @State private var toggles = 0
    #endif

    private var rowAction: PickerRowAction {
        PickerRowAction(
            perform: { playsHaptic, work in pick(playsHaptic: playsHaptic, work) },
            refocus: {
                #if os(macOS)
                    if selection == .many { searchFocused = true }
                #endif
            })
    }

    #if os(macOS)
        /// The search over the rows, which the search narrows once typed. Done is not the
        /// default: Return belongs to the search, which picks its only match.
        var body: some View {
            MacSheet(
                title: title, size: .picker, cancel: nil,
                primary: .init(PickerText.done, isDefault: false) { dismiss() },
                escape: { FilterSearchField.escape(clearing: $model.query) { dismiss() } },
                openingFocus: .firstField
            ) {
                VStack(spacing: 0) {
                    FilterSearchField(
                        prompt: searchPrompt, query: $model.query, isFocused: $searchFocused,
                        onSubmit: submitSearch
                    )
                    .padding(.horizontal, MacStyle.sheetMargin)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            header
                                .padding(.horizontal, MacRowStyle.labelInset)
                            if let failure = model.failure {
                                FailureText(failure)
                                    .padding(.horizontal, MacRowStyle.labelInset)
                            }
                            if let hint = model.hint {
                                Text(hint)
                                    .font(MacStyle.secondary)
                                    .foregroundStyle(Palette.textSecondary)
                                    .padding(.horizontal, MacRowStyle.labelInset)
                            }
                            content(model, rowAction)
                        }
                        .padding(.horizontal, MacStyle.sheetMargin - MacRowStyle.labelInset)
                        .padding(.bottom, 12)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .modifier(question(model, rowAction))
            .onAppear { searchFocused = true }
            // The screen under this sheet disables its Find, so Command-F reaches this search.
            .focusedSceneValue(\.findAction, MenuAction { searchFocused = true })
        }
    #else
        var body: some View {
            List {
                header
                if let failure = model.failure {
                    Text(failure)
                        .font(.platform(.footnote))
                        .foregroundStyle(Palette.danger)
                }
                if let hint = model.hint {
                    Text(hint)
                        .font(.platform(.footnote))
                        .foregroundStyle(.textSecondary)
                        .listRowSeparator(.hidden)
                }
                content(model, rowAction)
            }
            .listStyle(.plain)
            .modifier(question(model, rowAction))
            .sensoryFeedback(.impact(weight: .light), trigger: toggles)
            .pageBackground()
            .listSearch(text: $model.query, prompt: searchPrompt)
            .searchFocused($searchFocused)
            .onSubmit(of: .search, submitSearch)
            .toolbar {
                ConfirmToolbarItem {
                    Button(PickerText.done) { dismiss() }
                }
            }
            // The screen under this sheet disables its Find, so Command-F reaches this search.
            .focusedSceneValue(\.findAction, MenuAction { searchFocused = true })
        }
    #endif

    private func pick(playsHaptic: Bool, _ work: @escaping @MainActor () async -> Void) {
        finishPick(playsHaptic: playsHaptic)
        Task { await work() }
    }

    /// Answers a pick, from a row or from Return: a `.many` picker plays its haptic on iPhone and
    /// iPad and keeps the search focused on the Mac; a `.one` picker closes.
    private func finishPick(playsHaptic: Bool) {
        switch selection {
        case .many:
            #if os(macOS)
                // The field keeps focus, so the next item can be typed straight away.
                searchFocused = true
            #else
                if playsHaptic { toggles += 1 }
            #endif
        case .one:
            dismiss()
        }
    }

    private func submitSearch() {
        Task {
            switch await model.submitSearch() {
            case .nothing: searchFocused = true
            case .picked:
                finishPick(playsHaptic: true)
                // Return came from the search, so it keeps the search focused on every platform.
                if selection == .many { searchFocused = true }
            case .created:
                searchFocused = true
                if selection == .one { dismiss() }
            case .asked: break
            case .dismissKeyboard: searchFocused = false
            }
        }
    }
}

/// A group of picker rows under its heading, which VoiceOver reads as a heading.
struct PickerSection<Content: View>: View {
    let heading: String
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
            Text(heading)
                .font(MacStyle.secondary)
                .foregroundStyle(Palette.textSecondary)
                .padding(.horizontal, MacRowStyle.labelInset)
                .padding(.top, MacStyle.headingGap)
                .accessibilityAddTraits(.isHeader)
            content
        #else
            Section {
                content
            } header: {
                Text(heading)
            }
        #endif
    }
}

/// One picker row: an optional leading control, its label, then the pick glyph, as one button
/// that picks. VoiceOver reads `name`, which says the action and the whole row. Every picker row
/// draws through this, so they look and pick alike.
struct PickerRow<Label: View, LeadingControl: View>: View {
    let name: String
    let state: PickerRowState
    let selection: PickerSelection
    let press: @MainActor () -> Void
    let label: Label
    let leadingControl: LeadingControl?

    #if !os(macOS)
        @Environment(\.spacing) private var spacing
    #endif

    /// A row whose press runs its own rule, such as one that asks before it picks, with a control
    /// at its start that keeps its own press, such as play. The control sits in a row slot, so set
    /// the slot's glyph size on the row.
    init(
        name: String, state: PickerRowState, selection: PickerSelection, press: @escaping @MainActor () -> Void,
        @ViewBuilder label: () -> Label, @ViewBuilder leadingControl: () -> LeadingControl
    ) {
        self.name = name
        self.state = state
        self.selection = selection
        self.press = press
        self.label = label()
        self.leadingControl = leadingControl()
    }

    var body: some View {
        Button(action: press) {
            HStack(spacing: rowSpacing) {
                // Holds the control's place, so the whole row lights up as one under the pointer
                // and the control drawn over it keeps its own press.
                if leadingControl != nil {
                    RowActionSlot.empty(holdingGlyphHeight: true)
                }
                label
                    #if !os(macOS)
                        .foregroundStyle(.textPrimary)
                    #endif
                    .frame(maxWidth: .infinity, alignment: .leading)
                PickerRowGlyph(state: state, selection: selection)
            }
            #if !os(macOS)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            #endif
        }
        #if os(macOS)
            .buttonStyle(.macRow)
        #else
            // The automatic style takes the list's row highlight.
            .buttonStyle(.automatic)
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(state == .open ? .isButton : [.isButton, .isSelected])
        #if os(macOS)
            // On the Mac the joined element offers no press of its own, so VoiceOver gets one here.
            .accessibilityAction { press() }
        #else
            .scaledRowInsets()
        #endif
        .overlay(alignment: .leading) {
            if let leadingControl {
                leadingControl
                    #if os(macOS)
                        .padding(.leading, MacRowStyle.labelInset)
                    #endif
            }
        }
    }

    private var rowSpacing: CGFloat {
        #if os(macOS)
            8
        #else
            spacing(12)
        #endif
    }
}

extension PickerRow where LeadingControl == EmptyView {
    /// A row whose press picks through the sheet's ``PickerRowAction``, then runs `work`.
    init(
        name: String, state: PickerRowState, selection: PickerSelection, action: PickerRowAction,
        work: @escaping @MainActor () async -> Void, @ViewBuilder label: () -> Label
    ) {
        self.name = name
        self.state = state
        self.selection = selection
        press = { action(work) }
        self.label = label()
        leadingControl = nil
    }
}

/// A picker row's glyph: on the Mac a + or a check, on iPhone and iPad a + that becomes a check
/// in a `.many` picker and a selection mark in a `.one` picker.
private struct PickerRowGlyph: View {
    let state: PickerRowState
    let selection: PickerSelection

    var body: some View {
        #if os(macOS)
            MacPickGlyph(kind: macKind)
        #else
            switch selection {
            case .many: PickGlyph(isAdded: state == .taken)
            case .one: SelectionMark(.single(isChosen: state == .chosen))
            }
        #endif
    }

    #if os(macOS)
        private var macKind: MacPickGlyph.Kind {
            switch (selection, state) {
            case (_, .chosen), (_, .taken): .done
            case (.many, .open): .add
            case (.one, .open): .addOnHighlight
            }
        }
    #endif
}
