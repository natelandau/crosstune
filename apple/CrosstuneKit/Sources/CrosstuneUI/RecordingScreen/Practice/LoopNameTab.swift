import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// A loop's name tab at the top of its stretch of the waveform. The selected loop's tab is a
/// button that opens its name field in place; any other loop's tab only names it, so a tap on
/// it reaches the waveform and selects the loop.
struct LoopNameTab: View {
    let model: PracticeModel
    let loop: PlacedLoop
    /// The loop's row, which names it.
    let row: RecordingLoop?
    let isSelected: Bool
    /// The widest the tab may grow before it truncates.
    let maxWidth: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let name = row.map(model.name) ?? ""
        if model.renaming == loop.id {
            LoopNameField(model: model, id: loop.id, color: Palette.loop(loop.color, scheme: colorScheme))
        } else if isSelected {
            Button {
                model.beginRename(loop.id)
            } label: {
                tabLabel(name)
                    .frame(minHeight: minimumTapTarget, alignment: .top)
                    .contentShape(.rect)
            }
            #if os(macOS)
                .buttonStyle(.labelOnly)
            #else
                .buttonStyle(.plain)
            #endif
            .accessibilityLabel(name)
            .accessibilityHint(PracticeText.rename)
        } else {
            tabLabel(name)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func tabLabel(_ name: String) -> some View {
        LoopNameLabel(name: name, color: Palette.loop(loop.color, scheme: colorScheme))
            .frame(maxWidth: maxWidth, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A loop's name on its color, as its tab shows it. Use it wherever a loop is named over the
/// waveform, so every drawing of a loop's name matches the recording screen's.
struct LoopNameLabel: View {
    let name: String
    let color: Color

    var body: some View {
        Text(name)
            .contentMask()
            .font(.platform(.footnote).weight(.semibold))
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(Palette.onAccentFill)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color, in: UnevenRoundedRectangle(bottomLeadingRadius: 5, bottomTrailingRadius: 5))
    }
}

/// A loop's name being edited in its tab. Return saves; leaving the field, or touching the
/// waveform, saves what it holds, unless a suggestion chip or Escape closes it first. It opens
/// on the stored label, empty for an unnamed loop.
struct LoopNameField: View {
    let model: PracticeModel
    let id: String
    let color: Color

    @State private var text: String
    @FocusState private var focused: Bool

    private static let width: CGFloat = 180
    private static let shape = UnevenRoundedRectangle(bottomLeadingRadius: 5, bottomTrailingRadius: 5)

    init(model: PracticeModel, id: String, color: Color) {
        self.model = model
        self.id = id
        self.color = color
        _text = State(initialValue: model.renameText(id))
    }

    var body: some View {
        TextField(PracticeText.loopName, text: $text)
            .contentMask()
            .textEntry(.name)
            #if os(macOS)
                .textFieldStyle(.macTitleField)
            #else
                .textFieldStyle(.plain)
                .font(.platform(.footnote))
            #endif
            .padding(.horizontal, 8)
            .frame(width: Self.width)
            .frame(minHeight: 32)
            // The field sits over the waveform, so it takes a fill of its own.
            .background(.background, in: Self.shape)
            #if !os(macOS)
                .overlay { Self.shape.strokeBorder(color) }
            #endif
            .submitLabel(.done)
            .focused($focused)
            .onSubmit { model.commitRename(text, for: id) }
            .onKeyPress(.escape) {
                model.cancelRename()
                return .handled
            }
            .onChange(of: text, initial: true) { _, value in
                let capped = LoopModel.cappedLabel(value)
                if capped != value { text = capped }
                model.renameTyped(capped)
            }
            .onAppear { focused = true }
            .onChange(of: focused) { _, isFocused in
                if !isFocused, model.renaming == id { model.renameLostFocus(text) }
            }
            #if os(iOS)
                // The keyboard covers the mode panel, so the suggestions show above the keyboard.
                .toolbar {
                    let suggestions = model.suggestions(for: id)
                    if focused, !suggestions.isEmpty {
                        ToolbarItem(placement: .keyboard) {
                            LoopSuggestionChips(model: model, id: id, suggestions: suggestions)
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            #endif
    }
}

#if os(macOS)
    /// The tune's parts as names for the loop being renamed. A chip writes its name once and
    /// closes the field. With no loop being renamed, or no parts to suggest, the row keeps its
    /// height with nothing showing.
    struct LoopSuggestions: View {
        let model: PracticeModel
        /// The loop being renamed, if any.
        let id: String?

        var body: some View {
            if let id, case let suggestions = model.suggestions(for: id), !suggestions.isEmpty {
                LoopSuggestionChips(model: model, id: id, suggestions: suggestions)
            } else {
                Chip(.choice(isChosen: false)) {
                } label: {
                    Text(PracticeText.suggestions)
                }
                .reserved(shown: false)
            }
        }
    }
#endif

/// The suggestion chips for the loop `id`, in a row that scrolls sideways.
struct LoopSuggestionChips: View {
    let model: PracticeModel
    let id: String
    let suggestions: [String]

    @Environment(\.spacing) private var spacing

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: spacing.chipGap) {
                ForEach(suggestions, id: \.self) { label in
                    Chip(.choice(isChosen: false)) {
                        model.commitRename(label, for: id)
                    } label: {
                        Text(label)
                    }
                    // A press keeps the field's focus, so its text is not saved first.
                    .leavesFocusOnPress()
                }
            }
        }
        .scrollIndicators(.never)
        .accessibilityLabel(PracticeText.suggestions)
    }
}
