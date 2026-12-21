import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// The top of a tune's page, on the page background: the key tile in the key's color, the title in
/// the page title role with the tune's other names, Archived when it is, the property buttons,
/// and the action button row. The title renames in place, and the tile opens the key editor, a
/// dashed "+ Key" while the tune has no key.
struct TuneHeader: View {
    /// The key tile of a tune with no key.
    nonisolated static let addKey = "Add Key"

    let model: TuneModel
    let detail: TuneDetail
    /// More's items the screen carries out; nil leaves More off the title's row.
    var more: TuneMoreHandlers?
    /// Hears whether the title is on screen as the page scrolls.
    let onTitleShows: (Bool) -> Void

    @Environment(\.tunePageLeaving) private var leaving
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    /// What the key tile shows.
    enum KeyTileLabel: Equatable {
        /// The key and its mode, when the mode is one worth naming.
        case key(String, mode: String?)
        case empty
    }

    nonisolated static func keyTile(_ detail: TuneDetail) -> KeyTileLabel {
        guard let keyMode = KeyModeText(key: detail.tune.key, modes: detail.tune.modes) else { return .empty }
        let mode = detail.tune.modes.first.flatMap { KeyModeText.isNamed($0) ? $0 : nil }
        return .key(keyMode.key, mode: mode)
    }

    nonisolated static func keyTileLabel(_ tileLabel: KeyTileLabel) -> String {
        switch tileLabel {
        case .key(let key, let mode):
            "\(TuneRowText.keyPrefix), \(KeyModeText(key: key, modes: mode.map { [$0] } ?? [])?.spoken ?? key)"
        case .empty: addKey
        }
    }

    /// The tile is smaller beside a phone's title, which has less room to share.
    nonisolated static func keyTileSize(compact: Bool) -> CGFloat {
        compact ? 54 : 64
    }

    private var compact: Bool {
        #if os(iOS)
            sizeClass == .compact
        #else
            false
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TuneHeaderRow { size in
                KeyTile(model: model, detail: detail, size: size)
            } title: {
                HStack(alignment: .top, spacing: 8) {
                    RenamableTitle(
                        title: detail.tune.title, leaving: leaving, placeholder: TuneFieldLabels.title,
                        characterLimit: Vocabulary.Limits.Tune.title, onTitleShows: onTitleShows
                    ) { next in
                        model.write { $0.title = next }
                    }
                    if let more, !compact {
                        Spacer(minLength: 0)
                        moreMenu(more)
                    }
                }
                if let alternateTitles = detail.alternateTitles {
                    Text(alternateTitles)
                        .contentMask()
                        .font(PageStyle.secondary)
                        .foregroundStyle(.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if detail.isArchived {
                    Badge(TuneRowText.archived)
                }
            }
            if let failure = model.failure(at: .screen) {
                FailureText(failure)
            }
            TunePropertyButtons(model: model, detail: detail)
            TuneActionButtons(detail: detail, playFirst: detail.playFirst)
                .heroActionButtons()
                .frame(maxWidth: compact ? .infinity : Self.actionRowMaxWidth, alignment: .leading)
        }
    }

    /// More, centered on the title's first line however many lines the title takes.
    private func moreMenu(_ more: TuneMoreHandlers) -> some View {
        Text(verbatim: " ")
            .headerTitleType()
            .hidden()
            .overlay {
                TuneMoreMenu(
                    model: model, detail: detail, onEditAll: more.editAll, confirmsDelete: more.confirmsDelete,
                    onDelete: more.delete
                )
                .menuIndicator(.hidden)
                .iconButtonAppearance { $0.textButtonMenuAppearance() }
                .fixedSize()
                .disabled(leaving)
            }
    }

    /// Beside a wide page's content the action buttons keep a button's width rather than stretching.
    private static let actionRowMaxWidth: CGFloat = 520
}

/// The header's first line: the key tile's slot with the title beside it. The new-tune draft lays
/// its title out in the same line, so the title stays put as the draft becomes the tune's page.
struct TuneHeaderRow<Tile: View, Title: View>: View {
    @ViewBuilder let tile: (_ size: CGFloat) -> Tile
    @ViewBuilder let title: () -> Title

    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        HStack(alignment: Self.tileAlignment, spacing: 16) {
            tile(TuneHeader.keyTileSize(compact: compact))
            VStack(alignment: .leading, spacing: 4) {
                title()
            }
        }
        #if os(macOS)
            .columnTitleBaseline(.page, size: MacStyle.pageTitleSize)
        #endif
    }

    private var compact: Bool {
        #if os(iOS)
            sizeClass == .compact
        #else
            false
        #endif
    }

    #if os(macOS)
        /// Top, so the title's first baseline sits on the column baseline every pane shares,
        /// whatever the tile's height.
        private static var tileAlignment: VerticalAlignment { .top }
    #else
        private static var tileAlignment: VerticalAlignment { .center }
    #endif
}

/// The key as a tile in its pill's colors, or a dashed "+ Key" with none, which opens the key
/// editor anchored on itself.
private struct KeyTile: View {
    let model: TuneModel
    let detail: TuneDetail
    let size: CGFloat

    @Environment(\.focusesKeyTile) private var focusesKeyTile
    @State private var editing = false
    #if !os(macOS)
        @FocusState private var focused: Bool
    #endif
    @AccessibilityFocusState private var accessibilityFocused: Bool

    var body: some View {
        let tileLabel = TuneHeader.keyTile(detail)
        Button {
            editing = true
        } label: {
            label(tileLabel)
                .contentShape(KeyTileFace.shape(size: size))
        }
        .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.tilePressedOpacity))
        .accessibilityLabel(TuneHeader.keyTileLabel(tileLabel))
        // The tile's type does not grow with the text size, so a long press shows it enlarged.
        .accessibilityShowsLargeContentViewer()
        #if !os(macOS)
            .focused($focused)
        #endif
        .accessibilityFocused($accessibilityFocused)
        .onAppear {
            guard focusesKeyTile else { return }
            #if !os(macOS)
                focused = true
            #endif
            accessibilityFocused = true
        }
        .attributeEditor(
            for: .key, detail: detail, isPresented: $editing, label: TuneFieldLabels.key, write: model.write)
    }

    @ViewBuilder private func label(_ tileLabel: TuneHeader.KeyTileLabel) -> some View {
        switch tileLabel {
        case .key(let key, let mode):
            KeyTileFace(key: key, mode: mode, size: size)
        case .empty:
            HStack(spacing: 2) {
                Image(systemName: "plus")
                    .font(PageStyle.secondary.weight(.semibold))
                Text(TuneFieldLabels.key)
                    .font(PageStyle.secondary.weight(.medium))
            }
            .lineLimit(1)
            .foregroundStyle(.textSecondary)
            // The tile's size is fixed, so larger type would wrap the label inside it.
            .dynamicTypeSize(...DynamicTypeSize.large)
            .frame(width: size, height: size)
            .overlay {
                KeyTileFace.shape(size: size).strokeBorder(Palette.borderStrong, style: PageStyle.dashedOutline)
            }
        }
    }
}

/// The header's title as a field: the page title's type, wrapping as the heading does, one line
/// however it is typed. Return commits, as does a newline pasted or typed, and Escape cancels.
struct HeaderTitleField: View {
    let text: Binding<String>
    let focused: FocusState<Bool>.Binding
    var placeholder = TuneFieldLabels.title
    var characterLimit = Vocabulary.Limits.Tune.title
    let onCommit: () -> Void
    let onCancel: () -> Void

    var body: some View {
        // Vertical, so a long title wraps as the heading it covers does.
        TextField(placeholder, text: oneLine, axis: .vertical)
            .contentMask()
            .textEntry(.name)
            #if os(macOS)
                .textFieldStyle(.macTitleField(.page))
            #else
                .textFieldStyle(.plain)
                .pageTitleFont()
            #endif
            .characterLimit(characterLimit, text: oneLine)
            .focused(focused)
            .submitLabel(.done)
            .onSubmit(onCommit)
            #if os(macOS)
                .onExitCommand(perform: onCancel)
            #else
                .onKeyPress(.escape) {
                    onCancel()
                    return .handled
                }
            #endif
    }

    /// The text with every newline taken out, since a wrapping field types Return as one; a
    /// newline commits.
    private var oneLine: Binding<String> {
        Binding {
            text.wrappedValue
        } set: { typed in
            guard typed.contains(where: \.isNewline) else {
                text.wrappedValue = typed
                return
            }
            text.wrappedValue = typed.filter { !$0.isNewline }
            onCommit()
        }
    }
}

/// The edit glyph beside the header's title that turns it into a field.
struct RenameButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(RenamableTitle.rename, systemImage: EditGlyph.systemImage)
                .labelStyle(.iconOnly)
        }
        .iconButtonAppearance { $0.buttonStyle(.text) }
        .accessibilityLabel("\(RenamableTitle.rename) \(title)")
        #if os(macOS)
            .help(RenamableTitle.rename)
        #endif
    }
}

extension View {
    /// The header title's type and wrapping, shared by the heading and whatever takes its place.
    func headerTitleType() -> some View {
        pageTitleFont()
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension EnvironmentValues {
    /// True on a page that replaces the new-tune draft its tune was made on by Return, whose
    /// key tile then takes VoiceOver's focus, and the keyboard's on iPhone and iPad.
    @Entry var focusesKeyTile = false
}
