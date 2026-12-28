import CrosstuneDesign
import SwiftUI

/// Shows a playlist while it is read, with how many tunes came so far. No service says how many there
/// are in all.
struct PlaylistReadingPage: View {
    let model: ImportModel

    @AccessibilityFocusState private var isProgressFocused: Bool

    var body: some View {
        ImportForm {
            if let note = model.playlistStopNote {
                ImportNoteSection(ImportNote(text: note, tryAgain: tryAgain))
            } else {
                ReviewSection {
                    HStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityHidden(true)
                        Text(ImportCopy.readingYourList)
                            .font(PageStyle.body.weight(.semibold))
                            .foregroundStyle(.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if let count = model.playlistRead?.tunes.count, count > 0 {
                            Text(CatalogSearch.tunes(count))
                                .font(PageStyle.secondary)
                                .foregroundStyle(.textSecondary)
                                .monospacedDigit()
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    .accessibilityFocused($isProgressFocused)
                }
            }
        }
        .onChange(of: model.playlistStopNote) { _, note in
            if let note { AccessibilityNotification.Announcement(note).post() }
        }
    }

    private func tryAgain() {
        model.retryPlaylist()
        // The progress is on screen only after this update.
        Task { isProgressFocused = true }
    }
}
