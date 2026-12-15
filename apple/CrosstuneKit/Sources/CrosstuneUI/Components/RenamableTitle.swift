import CrosstuneDesign
import SwiftUI

/// A page title, selectable. A tap or click on it turns it into a field. On the Mac so does
/// the Rename button beside it, which shows on hover or keyboard focus. Return or leaving saves,
/// Escape restores, and an emptied title restores the stored one rather than saving.
struct RenamableTitle: View {
    /// The title's rename control and action, named with the title it renames.
    static let rename = "Rename"

    /// How a rename ends: saved by Return, leaving the field, or the page going, or cancelled
    /// by Escape.
    enum RenameEnd {
        case commit, cancel
    }

    /// The title a rename saves: trimmed, and nil when that leaves it empty or unchanged, so an
    /// emptied title restores the stored one. The stored title can be a fallback shown in a name's
    /// place, which leaving unchanged therefore never turns into a name.
    nonisolated static func renamed(_ draft: String, from stored: String) -> String? {
        let next = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return next.isEmpty || next == stored ? nil : next
    }

    /// The title a rename's end saves, or nil to keep the stored one.
    nonisolated static func renameResult(_ end: RenameEnd, draft: String, stored: String) -> String? {
        end == .commit ? renamed(draft, from: stored) : nil
    }

    let title: String
    /// False leaves the title as plain text: a tap starts no rename and no Rename button shows.
    var isRenamable = true
    /// True while the page swaps to another item, when a rename would land on the one being left.
    var leaving = false
    /// What the emptied field shows.
    let placeholder: String
    let characterLimit: Int
    /// The most lines the title takes, or nil for as many as it needs.
    var lineLimit: Int?
    /// Hears whether the title is on screen as the page scrolls.
    var onTitleShows: (Bool) -> Void = { _ in }
    /// Saves the new name.
    let onRename: (String) async -> Void

    /// The title being typed, or nil while it is not being renamed.
    @State private var draft: String?
    /// The title the field opened with. Left as it was, it saves nothing, even once the shown
    /// title changes under the field, so a stand-in such as an unnamed recording's date never
    /// becomes its name.
    @State private var opened = ""
    @FocusState private var fieldFocused: Bool

    /// Only the Mac shows the rename button, on hover or focus. On touch the title renames on a tap,
    /// and a button beside it would wrap most names.
    #if os(macOS)
        static let platformShowsRenameButton = true
    #else
        static let platformShowsRenameButton = false
    #endif

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            ZStack(alignment: .topLeading) {
                // Kept under the field, so the bar's watch on the title holds while renaming.
                Text(title)
                    .contentMask()
                    .headerTitleType()
                    .lineLimit(lineLimit)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                    .onScrollVisibilityChange(threshold: 0.5, onTitleShows)
                    .opacity(draft == nil ? 1 : 0)
                    .onTapGesture { start() }
                    // Where no Rename button shows, VoiceOver still reaches renaming from the title.
                    .accessibilityActions {
                        if isRenamable && !leaving { Button(Self.rename, action: start) }
                    }
                if draft != nil {
                    HeaderTitleField(
                        text: draftText, focused: $fieldFocused, placeholder: placeholder,
                        characterLimit: characterLimit, onCommit: { finish(.commit) }
                    ) {
                        finish(.cancel)
                    }
                    .onAppear { fieldFocused = true }
                }
            }
            if isRenamable, Self.platformShowsRenameButton, draft == nil, !leaving {
                RenameButton(title: title, action: start)
                    #if os(macOS)
                        // A pointer finds it on the title and the keyboard by focus.
                        .macRevealedOnHoverOrFocus()
                    #endif
            }
        }
        #if os(macOS)
            .macRevealRegion()
        #endif
        .onChange(of: fieldFocused) { _, focused in
            if !focused { finish(.commit) }
        }
        // A rename open as the page goes saves what was typed.
        .onDisappear { finish(.commit) }
    }

    private var draftText: Binding<String> {
        Binding {
            draft ?? ""
        } set: {
            draft = $0
        }
    }

    private func start() {
        guard isRenamable, !leaving, draft == nil else { return }
        opened = title
        draft = title
    }

    private func finish(_ end: RenameEnd) {
        guard let typed = draft else { return }
        draft = nil
        guard let next = Self.renameResult(end, draft: typed, stored: title), next != opened else { return }
        Task { await onRename(next) }
    }
}
