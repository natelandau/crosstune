import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import SwiftUI

/// The editor of a list of names, such as a recording's players: the names as capsules, a Name
/// field where Return or a comma adds a name, the names used before or the matches for the typed
/// text, and Rename on a capsule's press. Put it in an attribute editor's body.
struct NameListEditor: View {
    let label: String
    @Binding var names: [String]
    /// Runs after a rename changed the list, with where it changed the name.
    let onRenamed: (NameRenameScope) -> Void
    /// Runs after Change Everywhere renamed the name in the library and in this list, so a host
    /// holding other unsaved lists of names can rename the name in those too.
    private let onChangedEverywhere: ((NameRename) async -> Void)?

    private let model: NameListEditorModel
    private let focusesOnAppear: Bool
    @State private var fieldFocused: Bool
    #if os(iOS)
        @State private var focusHold = NameFieldFocusHold()
        /// Where the suggestions end on screen, to tell whether the keyboard covers them, or nil
        /// while none show.
        @State private var suggestionsBottom: CGFloat?
        /// The height of the capsules, or of the line that says there are none.
        @State private var namesHeight: CGFloat = 0
        /// The open keyboard's top in the window, or nil while it is closed.
        @State private var keyboardTop: CGFloat?
        private static let fieldID = "name-field"
    #endif
    #if os(macOS)
        @FocusState private var macFieldFocused: Bool
        /// The Mac field's text, written back from the model after each edit, so a comma that
        /// became a name, or text cut to a name's length, shows at once.
        @State private var macText = ""
    #endif

    @Environment(\.store) private var store
    @Environment(\.commands) private var commands
    @Environment(\.spacing) private var spacing
    #if os(iOS)
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #endif

    /// - Parameters:
    ///   - label: The list's label, such as Players: the capsules' accessible name.
    ///   - model: The editor's model, which the host owns: it adds the text still in the field as
    ///     the editor saves (``NameListEditorModel/commitPending(names:)``) and drops it on Escape
    ///     (``NameListEditorModel/discardPending()``).
    ///   - focusesOnAppear: Whether the Name field takes focus as it appears, as in an editor that
    ///     opens to add a name. False in a form, where it is one field of many.
    ///   - onChangedEverywhere: Runs with each Change Everywhere, after this list took it.
    init(
        label: String, names: Binding<[String]>, model: NameListEditorModel, focusesOnAppear: Bool = true,
        onRenamed: @escaping (NameRenameScope) -> Void, onChangedEverywhere: ((NameRename) async -> Void)? = nil
    ) {
        self.label = label
        _names = names
        self.model = model
        self.focusesOnAppear = focusesOnAppear
        _fieldFocused = State(initialValue: focusesOnAppear)
        self.onRenamed = onRenamed
        self.onChangedEverywhere = onChangedEverywhere
    }

    var body: some View {
        #if os(iOS)
            ScrollViewReader { proxy in
                editor
                    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) {
                        keyboardTop = focusHold.keyboardTop($0)
                        revealSuggestions(proxy)
                    }
                    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) {
                        _ in keyboardTop = nil
                    }
                    // Two changes can push the list under the open keyboard with no scroll by the
                    // person: the index loading and a row of capsules coming or going. Typing,
                    // which changes the matches, never re-scrolls, so a scroll by hand stays.
                    // Checked after the layout pass, which moves the list's bottom.
                    .onChange(of: model.index.count) { Task { @MainActor in revealSuggestions(proxy) } }
                    .onChange(of: namesHeight) { Task { @MainActor in revealSuggestions(proxy) } }
            }
        #else
            editor
        #endif
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: spacing(8)) {
            Group {
                if names.isEmpty {
                    Text(NamesCopy.noNames)
                        .font(.platform(.subheadline))
                        .foregroundStyle(.textSecondary)
                } else {
                    capsules
                }
            }
            #if os(iOS)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    namesHeight = $0
                }
            #endif
            VStack(alignment: .leading, spacing: spacing(6)) {
                field
                    #if os(iOS)
                        .id(Self.fieldID)
                    #endif
                Text(NamesCopy.nameHelp)
                    .font(.platform(.footnote))
                    .foregroundStyle(.textSecondary)
                if let failure = model.failure { FailureText(failure) }
            }
            #if os(iOS)
                NameSuggestionList(model: model, names: $names, focusHold: focusHold, bottom: $suggestionsBottom)
            #else
                NameSuggestionList(model: model, names: $names)
            #endif
        }
        .renameNameAlert(
            model: model, canChangeEverywhere: commands != nil, onChangeEverywhere: changeEverywhere,
            onChangeHereOnly: changeHereOnly
        )
        .onChange(of: model.announcement) { _, announcement in
            if let announcement { AccessibilityNotification.Announcement(announcement.text).post() }
        }
        .task { await model.loadIndex(from: store) }
        #if os(macOS)
            .onAppear {
                macText = model.text
                if focusesOnAppear { macFieldFocused = true }
            }
        #endif
    }

    // MARK: - Capsules

    private var capsules: some View {
        FlowLayout {
            ForEach(names, id: \.self) { name in
                Chip(
                    removable: name, isSelected: model.selectedName.map { sameText($0, name) } ?? false,
                    removeLabel: NamesCopy.removeName(name), valueHint: NamesCopy.renameHint,
                    onRemove: {
                        #if os(iOS)
                            focusHold.hold()
                        #endif
                        model.remove(name, names: &names)
                    },
                    action: { model.beginRename(name, in: names) })
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    // MARK: - The Name field

    @ViewBuilder private var field: some View {
        #if os(macOS)
            LabeledContent {
                TextField(NamesCopy.nameLabel, text: $macText, prompt: Text(NamesCopy.namePlaceholder))
                    .contentMask()
                    .textEntry(.name)
                    .labelsHidden()
                    .textFieldStyle(.macField)
                    .focused($macFieldFocused)
                    .accessibilityHint(model.isFull(names) ? NamesCopy.listFull : "")
                    .onSubmit { model.submit(names: &names) }
                    .onKeyPress(.delete, phases: .down) { _ in
                        model.deleteBackward(names: &names) ? .handled : .ignored
                    }
                    .onChange(of: macText) { _, typed in
                        guard typed != model.text else { return }
                        model.setText(typed, names: &names)
                        if macText != model.text { macText = model.text }
                    }
                    .onChange(of: model.text) { _, kept in
                        if macText != kept { macText = kept }
                    }
            } label: {
                Text(NamesCopy.nameLabel)
            }
        #else
            HStack(spacing: spacing(12)) {
                // The field carries the name, so VoiceOver reads it once.
                Text(NamesCopy.nameLabel)
                    .accessibilityHidden(true)
                NameTextField(
                    accessibilityLabel: NamesCopy.nameLabel,
                    accessibilityHint: model.isFull(names) ? NamesCopy.listFull : "",
                    placeholder: NamesCopy.namePlaceholder,
                    text: model.text, isFocused: $fieldFocused, focusHold: focusHold,
                    onChange: { typed in
                        model.setText(typed, names: &names)
                        return model.text
                    },
                    onPaste: { pasted, fieldText in
                        model.paste(pasted, giving: fieldText, names: &names) ? model.text : nil
                    },
                    onSubmit: { model.submit(names: &names) },
                    onDeleteBackwardWhenEmpty: { model.deleteBackward(names: &names) }
                )
                .contentMask()
            }
            .filledFieldFrame(isFocused: fieldFocused)
            .onTapGesture { fieldFocused = true }
        #endif
    }

    // MARK: - Suggestions

    #if os(iOS)
        /// While the keyboard is open over the Name field, scrolls the editor up as far as the
        /// field allows when the keyboard covers the end of the suggestions, such as Show All
        /// under a composer's Used Before. The field stays in view, since the person is typing in
        /// it.
        private func revealSuggestions(_ proxy: ScrollViewProxy) {
            guard fieldFocused, let suggestionsBottom, let keyboardTop, suggestionsBottom > keyboardTop
            else { return }
            withAnimation(Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion)) {
                proxy.scrollTo(Self.fieldID, anchor: .top)
            }
        }
    #endif

    // MARK: - Rename

    private func changeHereOnly() {
        if model.renameHere(names: &names) { onRenamed(.here) }
    }

    /// Closes the alert at once, then renames everywhere, then in the list as it is by then.
    private func changeEverywhere() {
        guard let commands, let rename = model.takeRename() else { return }
        Task {
            guard await model.renameEverywhere(rename, commands: commands, store: store) else { return }
            names = rename.applied(to: names)
            await onChangedEverywhere?(rename)
            onRenamed(.everywhere)
        }
    }
}
