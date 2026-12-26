import CrosstuneCommands
import CrosstuneDesign
import CrosstuneVocabulary
import CrosstuneWidgetData
import SwiftUI

/// Words the list's play controls show.
public enum ListPlayText {
    public static let play = MediaText.play
    public static let pause = MediaText.pause
    public static let shuffle = ListLabels.shuffle
    public static let none = "No tunes in this list can play"

    public static func count(playable: Int, total: Int) -> String {
        "\(groupedThousands(playable)) of \(groupedThousands(total)) tunes will play"
    }

    /// The line under the buttons for what a list can play now.
    public static func line(for report: PlaylistReport) -> String {
        report.playable.isEmpty ? none : count(playable: report.playable.count, total: report.total)
    }
}

/// What a list can play now, and what its Play and Shuffle do.
struct ListPlayAvailability {
    /// The list as it plays, which turns Play into a pause and resume control.
    struct Playing {
        let isPlaying: Bool
        /// False while the next tune loads, when the player still holds the one being left.
        let isSettled: Bool
        /// Whether the player bar carries play and pause for the item; see
        /// ``PlayerModel/playsInBar``.
        var playsInBar = true
        /// Whether the link in the player's embed is stopped; see ``PlayerModel/isEmbedStopped``.
        var isEmbedStopped = false

        /// Whether the list's play and pause controls stay in place, disabled, as Pause: for a
        /// link playing in its embed, which the player bar stops rather than pauses. A stopped
        /// embed offers Play instead, which plays the link again.
        var isHeld: Bool { isSettled && !playsInBar && !isEmbedStopped }
        /// Whether the list's play and pause controls offer Pause rather than Play.
        var showsPause: Bool { isPlaying || isHeld }
    }

    let report: PlaylistReport
    /// False when no playlist player is available, or while a recording is being recorded.
    let canStart: Bool
    /// Non-nil while this list plays.
    var playing: Playing? = nil
    /// Starts the list, or, while it plays, pauses and resumes it.
    let onPlay: () -> Void
    let onShuffle: () -> Void

    /// Play and Shuffle show while the list has a tune to play, or while it plays.
    var showsButtons: Bool { playing != nil || !report.playable.isEmpty }
    var showsPause: Bool { playing?.showsPause == true }
    var playLabel: String { showsPause ? ListPlayText.pause : ListPlayText.play }
    var playSymbol: String { showsPause ? Transport.symbols.pause : Transport.symbols.play }
    var isPlayDisabled: Bool { !canStart || playing?.isSettled == false || playing?.isHeld == true }
    var isShuffleDisabled: Bool { !canStart || report.playable.isEmpty }
}

/// Play and Shuffle for a list, with the line that says how many of its tunes will play. While
/// the list plays, Play pauses and resumes it; while a link plays in its embed, Pause stays in
/// place, disabled. With nothing to play, and the list not playing,
/// only the line shows. It is the list's first row, so it sets no margins of its own.
struct ListPlayControls: View {
    let offer: ListPlayAvailability

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(alignment: .leading, spacing: spacing.stackGap) {
            if offer.showsButtons { ListPlayButtons(offer: offer) }
            ListPlayLine(text: ListPlayText.line(for: offer.report))
        }
    }
}

/// The room ``ListPlayControls`` takes, held hidden while a list of `total` tunes waits to read
/// what can play, so the rows never move down when Play appears. It lays out the buttons and the
/// line as they show when every tune plays.
struct ListPlayRoom: View {
    let total: Int

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(alignment: .leading, spacing: spacing.stackGap) {
            ListPlayButtons(offer: nil)
            ListPlayLine(text: ListPlayText.count(playable: total, total: total))
        }
        .hidden()
        .accessibilityHidden(true)
    }
}

/// The line under a list's play buttons.
private struct ListPlayLine: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.platform(.footnote))
            .foregroundStyle(.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A list's Play and Shuffle in one action button row: Play the main action, Shuffle secondary.
/// With no `offer`, both are disabled and do nothing, for a room held while the list reads.
struct ListPlayButtons: View {
    let offer: ListPlayAvailability?

    var body: some View {
        ActionButtonRow {
            Button {
                offer?.onPlay()
            } label: {
                Label(offer?.playLabel ?? ListPlayText.play, systemImage: offer?.playSymbol ?? Transport.symbols.play)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.filled)
            .disabled(offer?.isPlayDisabled ?? true)
            Button {
                offer?.onShuffle()
            } label: {
                Label(ListPlayText.shuffle, systemImage: "shuffle")
            }
            .buttonStyle(.tinted)
            .disabled(offer?.isShuffleDisabled ?? true)
        }
    }
}
