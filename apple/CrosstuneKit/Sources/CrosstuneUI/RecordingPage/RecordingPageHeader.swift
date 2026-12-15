import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// The top of a recording's page on every platform: the tune it is filed under as a link in the
/// key's color, the title in the page title role, and the date and length under it. The title
/// renames in place. A recording with no tune shows nothing above its title.
struct RecordingPageHeader: View {
    let rows: ScreenRows
    let title: String
    let subtitle: String
    /// Opens the recording's tune; nil leaves the link inert.
    let onOpenTune: (() -> Void)?
    /// False for a recording the plan holds back, whose title then stays as it is.
    var isRenamable = true
    /// The most lines the title takes, or nil for as many as it needs.
    var titleLineLimit: Int?
    /// Hears whether the title is on screen as the page scrolls.
    var onTitleShows: (Bool) -> Void = { _ in }
    /// Why the last rename did not land, or nil.
    var renameFailure: String?
    /// Saves the recording's new name.
    let onRename: (String) async -> Void

    private static let tuneTileSize: CGFloat = 28

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if rows.tuneID != nil { tuneLink }
            RenamableTitle(
                title: title, isRenamable: isRenamable, placeholder: RecordingEditorText.nameLabel,
                characterLimit: Vocabulary.Limits.Recording.label, lineLimit: titleLineLimit,
                onTitleShows: onTitleShows, onRename: onRename)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .contentMask()
                    .font(PageStyle.secondary)
                    .monospacedDigit()
                    .foregroundStyle(.textSecondary)
            }
            if let renameFailure { FailureText(renameFailure) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        #if os(macOS)
            .padding(.horizontal, MacStyle.pageMargin)
            .padding(.top, MacStyle.headingGap)
        #else
            .padding(.horizontal, 16)
            .padding(.top, 8)
        #endif
    }

    private var tuneLink: some View {
        Button {
            onOpenTune?()
        } label: {
            HStack(spacing: 8) {
                if let key = rows.tuneKey.flatMap({ KeyModeText(key: $0, modes: [])?.key }) {
                    KeyTileFace(key: key, size: Self.tuneTileSize)
                        .accessibilityHidden(true)
                }
                Text(rows.tuneTitle ?? "")
                    .contentMask()
                    .font(PageStyle.secondary.weight(.medium))
                    .foregroundStyle(.textPrimary)
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.right")
                    .font(PageStyle.secondary.weight(.semibold))
                    .foregroundStyle(.textSecondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.labelOnly(pressedOpacity: ControlMetrics.tilePressedOpacity))
        .disabled(onOpenTune == nil)
        // The hint says what the tune title does; a "Linked Tune" label would collide with the Details row.
        .accessibilityHint("Opens the tune.")
    }
}
