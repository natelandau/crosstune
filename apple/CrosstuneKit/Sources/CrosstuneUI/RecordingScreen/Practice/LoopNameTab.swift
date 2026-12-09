import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// A loop's name tab at the top of its stretch of the waveform. The selected loop's tab is a
/// button that opens its name field, in place or in ``LoopNameBar`` in a short window, and
/// carries the loop's menu; any other loop's tab only names it, so a tap, a long press, or a
/// right-click on it reaches the waveform under it.
struct LoopNameTab: View {
    let model: PracticeModel
    let loop: PlacedLoop
    /// The loop's row, which names it.
    let row: RecordingLoop?
    let isSelected: Bool
    /// The widest the tab may grow before it truncates.
    let maxWidth: CGFloat
    /// Where the tab starts across the waveform, and the waveform's width, which hold its tap
    /// area inside the waveform.
    let tabLeft: CGFloat
    let waveformWidth: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// The width of the text an ellipsis needs, which grows with the text size.
    @ScaledMetric(relativeTo: .footnote) private var ellipsisWidth: CGFloat = 12
    @State private var tabWidth: CGFloat = 0

    /// Whether a tab `maxWidth` wide holds at least an ellipsis inside its padding. A tab with
    /// less is an empty block over the waveform, so it hides.
    static func hasRoom(maxWidth: CGFloat, ellipsisWidth: CGFloat) -> Bool {
        maxWidth >= LoopNameLabel.horizontalPadding * 2 + ellipsisWidth
    }

    /// The tap area of a selected tab `tabWidth` wide that starts at `tabLeft` on a waveform
    /// `waveformWidth` wide: where it starts, from the tab's leading edge, and its width. It is
    /// at least the touch target, centered on the tab, but slid inside the waveform near its
    /// ends, as a loop mark's target is.
    static func hitSpan(tabLeft: CGFloat, tabWidth: CGFloat, waveformWidth: CGFloat) -> (
        start: CGFloat, width: CGFloat
    ) {
        let target = LoopMarks.target(
            markLeft: Double(tabLeft), markWidth: Double(max(0, tabWidth)), minTargetPoints: Double(minimumTapTarget),
            timelineWidth: Double(waveformWidth))
        return (CGFloat(target.left) - tabLeft, CGFloat(target.width))
    }

    var body: some View {
        let name = row.map(model.name) ?? ""
        if model.renaming == loop.id, !LoopNameField.opensInBar(verticalSizeClass: verticalSizeClass) {
            LoopNameField(model: model, id: loop.id, color: Palette.loop(loop.color, scheme: colorScheme))
        } else if !Self.hasRoom(maxWidth: maxWidth, ellipsisWidth: ellipsisWidth) {
            if isSelected {
                // With its name hidden, the tab still takes a touch across the touch target,
                // centered where the tab would draw, and carries the loop's actions for
                // VoiceOver, which skips an element with no width.
                let target = Self.hitSpan(tabLeft: tabLeft, tabWidth: maxWidth, waveformWidth: waveformWidth)
                // A button, so Full Keyboard Access reaches it as it does a named tab.
                Button {
                    model.beginRename(loop.id)
                } label: {
                    Color.clear
                        .frame(width: target.width, height: minimumTapTarget)
                        .contentShape(.rect)
                }
                #if os(macOS)
                    .buttonStyle(.labelOnly)
                #else
                    .buttonStyle(.plain)
                #endif
                .contextMenu { LoopMenu(model: model, id: loop.id) }
                .offset(x: target.start)
                .loopAccessibility(model: model, id: loop.id, name: name)
            }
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
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                tabWidth = $0
            }
            .modifier(
                TapArea(
                    span: Self.hitSpan(tabLeft: tabLeft, tabWidth: tabWidth, waveformWidth: waveformWidth),
                    tabWidth: tabWidth)
            )
            // The tab covers the top of its loop, so it opens the loop's menu as the loop does.
            .contextMenu { LoopMenu(model: model, id: loop.id) }
            .loopAccessibility(model: model, id: loop.id, name: name)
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

/// Takes touches across `span`, measured from the tab's leading edge, without taking that room
/// in the layout.
private struct TapArea: ViewModifier {
    let span: (start: CGFloat, width: CGFloat)
    let tabWidth: CGFloat

    func body(content: Content) -> some View {
        let leading = -span.start
        let trailing = span.width - tabWidth + span.start
        content
            .padding(.leading, leading)
            .padding(.trailing, trailing)
            .contentShape(.rect)
            .padding(.leading, -leading)
            .padding(.trailing, -trailing)
    }
}

extension View {
    /// Name the selected loop for VoiceOver, open its name field on activation, and give it the
    /// loop's menu, which VoiceOver cannot reach by a long press on the waveform. Use it on every
    /// element that names the selected loop, so VoiceOver reaches the loop's actions wherever the
    /// loop shows.
    func loopAccessibility(model: PracticeModel, id: String, name: String) -> some View {
        accessibilityLabel(name)
            .accessibilityHint(PracticeText.rename)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.beginRename(id) }
            .accessibilityActions {
                Button(PracticeText.rename) { model.beginRename(id) }
                Button(PracticeText.deleteLoop) { model.deleteLoop(id) }
            }
    }
}

/// A loop's name on its color, as its tab shows it. Use it wherever a loop is named over the
/// waveform, so every drawing of a loop's name matches the recording screen's.
struct LoopNameLabel: View {
    let name: String
    let color: Color

    static let horizontalPadding: CGFloat = 8

    var body: some View {
        Text(name)
            .contentMask()
            .font(.platform(.footnote).weight(.semibold))
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(Palette.onAccentFill)
            .padding(.horizontal, Self.horizontalPadding)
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

    static let width: CGFloat = 180
    private static let shape = UnevenRoundedRectangle(bottomLeadingRadius: 5, bottomTrailingRadius: 5)

    /// The field's offset from the waveform's leading edge, for a tab that starts at `tabLeft`:
    /// at the tab, but pulled left to stay inside a waveform `waveformWidth` wide, so a loop near
    /// the right edge cannot push the field off screen.
    static func offset(tabLeft: CGFloat, waveformWidth: CGFloat) -> CGFloat {
        min(tabLeft, max(0, waveformWidth - width))
    }

    /// Whether the field opens in ``LoopNameBar`` rather than in its tab. A short window, as on
    /// a phone held sideways, has no room above the keyboard for the waveform the tab sits on.
    static func opensInBar(verticalSizeClass: UserInterfaceSizeClass?) -> Bool {
        #if os(iOS)
            verticalSizeClass == .compact
        #else
            false
        #endif
    }

    /// Whether the suggestions show in a bar on the keyboard while the field is focused.
    let suggestsOverKeyboard: Bool

    init(model: PracticeModel, id: String, color: Color, suggestsOverKeyboard: Bool = true) {
        self.model = model
        self.id = id
        self.color = color
        self.suggestsOverKeyboard = suggestsOverKeyboard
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
            .padding(.horizontal, LoopNameLabel.horizontalPadding)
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
                guard model.renaming == id else { return }
                // A field that moves, as when the phone turns, loses focus in one place and takes
                // it in the other, so taking it back keeps the field open.
                if isFocused { model.renameRegainedFocus() } else { model.renameLostFocus(text) }
            }
            #if os(iOS)
                // The keyboard covers loop editing's row, so the suggestions show above the keyboard.
                .toolbar {
                    let suggestions = model.suggestions(for: id)
                    if suggestsOverKeyboard, focused, !suggestions.isEmpty {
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

#if os(iOS)
    /// The name field of the loop `id` and the tune's parts as names, in a bar that sits on the
    /// keyboard. Use it where ``LoopNameField/opensInBar(verticalSizeClass:)`` holds, so the field
    /// shows while the keyboard is up.
    struct LoopNameBar: View {
        let model: PracticeModel
        let id: String
        let color: Color

        @Environment(\.spacing) private var spacing

        var body: some View {
            let suggestions = model.suggestions(for: id)
            HStack(spacing: spacing.chipGap) {
                LoopNameField(model: model, id: id, color: color, suggestsOverKeyboard: false)
                    .accessibilityShowsLargeContentViewer()
                if !suggestions.isEmpty {
                    LoopSuggestionChips(model: model, id: id, suggestions: suggestions)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Palette.pageBackground)
            // A short window has little height above the keyboard, and a bar taller than that
            // runs under the keyboard.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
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
                    // Shown where the chips' text size is capped, as in ``LoopNameBar``.
                    .accessibilityShowsLargeContentViewer()
                }
            }
        }
        .scrollIndicators(.never)
        // One group named for the chips, so the name never replaces each chip's own.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PracticeText.suggestions)
    }
}
