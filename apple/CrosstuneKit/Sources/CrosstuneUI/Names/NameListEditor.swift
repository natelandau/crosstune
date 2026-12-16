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

    private let hostModel: NameListEditorModel?
    @State private var ownModel = NameListEditorModel()
    @State private var fieldFocused = true
    @FocusState private var macFieldFocused: Bool

    @Environment(\.store) private var store
    @Environment(\.commands) private var commands

    /// Most rows the suggestions show before they scroll.
    private static let suggestionsMaxHeight: CGFloat = 264

    /// - Parameters:
    ///   - label: The list's label, such as Players: the capsules' accessible name.
    ///   - model: The editor's model, for a host that adds the text still in the field as it saves
    ///     (``NameListEditorModel/commitPending(names:)``) and drops it on Escape
    ///     (``NameListEditorModel/discardPending()``). Without one the editor keeps its own.
    init(
        label: String, names: Binding<[String]>, model: NameListEditorModel? = nil,
        onRenamed: @escaping (NameRenameScope) -> Void
    ) {
        self.label = label
        _names = names
        hostModel = model
        self.onRenamed = onRenamed
    }

    private var model: NameListEditorModel { hostModel ?? ownModel }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !names.isEmpty { capsules }
            VStack(alignment: .leading, spacing: 6) {
                field
                Text(NamesCopy.nameHelp)
                    .font(.platform(.footnote))
                    .foregroundStyle(.textSecondary)
                if let failure = model.failure { FailureText(failure) }
            }
            suggestionList
        }
        .renameNameAlert(
            model: model, canChangeEverywhere: commands != nil, onChangeEverywhere: changeEverywhere,
            onChangeHereOnly: changeHereOnly
        )
        .task { await model.loadIndex(from: store) }
        #if os(macOS)
            .onAppear { macFieldFocused = true }
        #endif
    }

    // MARK: - Capsules

    private var capsules: some View {
        FlowLayout {
            ForEach(names, id: \.self) { name in
                Chip(
                    removable: name, isSelected: model.selectedName.map { Names.same($0, name) } ?? false,
                    removeLabel: NamesCopy.removeName(name), onRemove: { model.remove(name, names: &names) },
                    action: { model.beginRename(name) })
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    // MARK: - The Name field

    @ViewBuilder private var field: some View {
        #if os(macOS)
            LabeledContent {
                TextField(NamesCopy.nameLabel, text: text, prompt: Text(NamesCopy.namePlaceholder))
                    .contentMask()
                    .textEntry(.name)
                    .labelsHidden()
                    .textFieldStyle(.macField)
                    .focused($macFieldFocused)
                    .onSubmit { model.submit(names: &names) }
                    .onKeyPress(.delete, phases: .down) { _ in
                        model.deleteBackward(names: &names) ? .handled : .ignored
                    }
            } label: {
                Text(NamesCopy.nameLabel)
            }
        #else
            HStack(spacing: 12) {
                Text(NamesCopy.nameLabel)
                NameTextField(
                    accessibilityLabel: NamesCopy.nameLabel, placeholder: NamesCopy.namePlaceholder,
                    text: model.text, isFocused: $fieldFocused,
                    onChange: { typed in
                        model.setText(typed, names: &names)
                        return model.text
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

    #if os(macOS)
        private var text: Binding<String> {
            Binding {
                model.text
            } set: {
                model.setText($0, names: &names)
            }
        }
    #endif

    // MARK: - Suggestions

    @ViewBuilder private var suggestionList: some View {
        let suggestions = model.suggestions(excluding: names)
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(suggestions.heading == .matches ? NamesCopy.matches : NamesCopy.usedBefore)
                    .font(.platform(.footnote).weight(.semibold))
                    .foregroundStyle(.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                ScrollView {
                    AttributesGroup(outlined: true) {
                        if let addText = suggestions.addText {
                            suggestionRow(NamesCopy.addName(addText), systemImage: "plus", isAction: true) {
                                model.pick(addText, names: &names)
                            }
                        }
                        ForEach(suggestions.names, id: \.self) { name in
                            suggestionRow(name) { model.pick(name, names: &names) }
                        }
                        if let count = suggestions.showAllCount {
                            suggestionRow(NamesCopy.showAllNames(count), isAction: true) {
                                model.showsAllNames = true
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: Self.suggestionsMaxHeight)
            }
        }
    }

    /// One suggestion: a name to add, or an action row in the accent, such as Add or Show All.
    private func suggestionRow(
        _ title: String, systemImage: String? = nil, isAction: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage).accessibilityHidden(true)
                }
                Text(title).contentMask()
            }
            .foregroundStyle(isAction ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.textPrimary))
            .fontWeight(isAction ? .medium : nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            #if !os(macOS)
                .frame(minHeight: minimumTapTarget)
            #endif
            .padding(.horizontal, PageStyle.attributesCardInset)
            .contentShape(.rect)
        }
        .buttonStyle(.pickRow)
    }

    // MARK: - Rename

    private func changeHereOnly() {
        if model.renameHere(names: &names) { onRenamed(.here) }
    }

    private func changeEverywhere() {
        guard let commands else { return }
        let listed = names
        Task {
            guard let renamed = await model.renameEverywhere(listed, commands: commands, store: store) else { return }
            names = renamed
            onRenamed(.everywhere)
        }
    }
}
