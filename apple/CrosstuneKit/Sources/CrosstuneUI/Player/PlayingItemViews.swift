import CrosstuneAudio
import CrosstuneAuth
import CrosstuneDesign
import CrosstuneStore
import CrosstuneSync
import SwiftUI
import os

// The parts of what plays that the phone's full player and the wide layouts' Now Playing panel
// both show.

/// The list or tune's name and the place in it, which opens the list or tune, lowering the
/// phone's full player.
struct QueuePlaceLink: View {
    let playback: PlaybackQueue
    /// Named apart from user content, which a `source` would read as to the mask check.
    let queueSource: QueueSource

    @Environment(\.openTune) private var openTune
    @Environment(\.openListFromAnywhere) private var openList

    var body: some View {
        if let name = playback.sourceName {
            Button(action: open) {
                Text(
                    FullPlayerText.position(sourceName: name, position: playback.position, count: playback.count)
                )
                .contentMask()
                .font(.platform(.subheadline).weight(.semibold))
                .multilineTextAlignment(.center)
                .frame(minHeight: minimumTapTarget)
                .contentShape(.rect)
            }
            .buttonStyle(.labelOnly)
            .foregroundStyle(.textPrimary)
            // Voice Control takes the name alone, without the place in it.
            .accessibilityInputLabels([name])
            .accessibilityAddTraits(.isLink)
            .frame(maxWidth: .infinity)
        }
    }

    private func open() {
        switch queueSource {
        case .list(let id): openList?(id)
        case .tune(let id): openTune?(id)
        }
    }
}

/// The playing item's title, which opens the tune it belongs to, over what the item is, when it
/// was recorded, and the tune's key, and a failure the player shows.
struct PlayingItemTitle: View {
    let player: PlayerModel
    let playback: PlaybackQueue?

    @Environment(\.openTune) private var openTune
    @Environment(\.spacing) private var spacing
    @Environment(\.store) private var store
    @State private var key: KeyModeText?

    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "PlayingItemTitle")

    /// The tune `item` belongs to, which its title opens; nil leaves the title plain text.
    static func tuneID(of item: PlayerItem?) -> String? {
        item?.recording?.tuneID ?? item?.link?.tuneID
    }

    var body: some View {
        VStack(spacing: spacing.rowLineGap) {
            title
            if let item = player.item, let line = FullPlayerText.kindLine(item, key: key?.shown) {
                Text(line)
                    .font(.platform(.subheadline))
                    .foregroundStyle(.textSecondary)
                    .accessibilityLabel(FullPlayerText.kindLine(item, key: key?.spoken) ?? line)
            }
            if let failure = player.failure {
                PlayerFailureText(failure)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .task(id: tuneID) { key = await readKey(tuneID) }
    }

    private var tuneID: String? { Self.tuneID(of: player.item) }

    @ViewBuilder private var title: some View {
        let text = Text(PlayerBar.title(player, playback))
            .contentMask()
            .font(.platform(.title2).weight(.bold))
            // In the Now Playing panel the title sits in a list row, which can size it a line
            // short and cut a long title off instead of wrapping it.
            .fixedSize(horizontal: false, vertical: true)
        if let tuneID, let openTune {
            Button {
                openTune(tuneID)
            } label: {
                text
                    .frame(minHeight: minimumTapTarget)
                    .contentShape(.rect)
            }
            .buttonStyle(.labelOnly)
            .foregroundStyle(.textPrimary)
            .accessibilityAddTraits([.isLink, .isHeader])
        } else {
            text
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// The key of tune `id`, nil when it has none or cannot be read.
    private func readKey(_ id: String?) async -> KeyModeText? {
        guard let id, let store else { return nil }
        do {
            let tune = try await store.read { db in try Tune.fetchOne(db, key: id) }
            return tune.flatMap { KeyModeText(key: $0.key, modes: $0.modes) }
        } catch {
            Self.logger.error("Tune \(id, privacy: .public) could not be read: \(error, privacy: .public)")
            return nil
        }
    }
}

/// What plays: a recording's waveform and times, an Apple Music song's card, or an embed's
/// own player at the width it is given.
struct PlayingItemStage: View {
    let player: PlayerModel
    let stage: EmbedStage
    let waveformHeight: CGFloat
    /// How much the embed shown here wins the player's web view over another view showing it.
    var prominence: EmbedStage.Prominence = .shown

    @Environment(AccountSession.self) private var session: AccountSession?

    var body: some View {
        if let item = player.item, let recording = item.recording {
            if let message = RecordingPlayerText.status(
                player.recordingAudio, hasFailed: player.audio.hasFailed, offline: session?.isOffline == true)
            {
                RecordingPlayerStatus(player: player, message: message)
            } else {
                PlayingItemWaveform(audio: player.audio, recording: recording, height: waveformHeight)
            }
        } else if let music = player.music {
            MusicPlayerCard(player: player, music: music, showsTitle: false)
        } else if let embed = player.embed {
            SizedEmbedView(stage: stage, embed: embed, prominence: prominence, cornerRadius: PageStyle.surfaceRadius)
        } else if player.linkAudio == .deciding {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: minimumTapTarget)
        }
    }
}

/// The recording's whole waveform as a scrubber, and the time played and the time left under
/// it. The parts that show the position read it themselves, so a new position rebuilds only
/// them.
private struct PlayingItemWaveform: View {
    let audio: any AudioPlayback
    let recording: Recording
    let height: CGFloat

    @Environment(\.store) private var store
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @Environment(\.spacing) private var spacing
    @State private var peaks: ShownPeaks?

    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "PlayingItemWaveform")

    var body: some View {
        let duration = audio.duration ?? 0
        VStack(spacing: spacing.rowLineGap) {
            WaveformScrubber(
                peaks: peaks, isPlaying: audio.isPlaying, position: { .seconds(audio.elapsed) },
                spokenPosition: { .seconds(audio.elapsed.rounded(.down)) }, duration: .seconds(duration),
                played: Palette.accent, unplayed: Wave.unplayed, name: PracticeText.waveform,
                onSeek: { audio.seek(to: $0 * duration) },
                onStep: { audio.skip(by: $0 ? WaveformView.seekStep : -WaveformView.seekStep) }
            )
            .disabled(duration <= 0)
            .frame(height: height)
            PlayingItemTimes(audio: audio)
        }
        .task(id: recording.id) { await loadPeaks() }
    }

    /// Shows the peaks on this device, fetching the server's waveform first when none are here.
    private func loadPeaks() async {
        guard let store else { return }
        if let found = await localPeaks(store) {
            peaks = found
            return
        }
        guard let engine, let data = await engine.peaks(recording.id) else { return }
        // What the server sends is the revision the row names.
        peaks = ShownPeaks(
            recording, peaks: WaveformFile.parse(data, recordingID: recording.id), peaksRev: recording.peaksRev)
    }

    private func localPeaks(_ store: CrosstuneStore) async -> ShownPeaks? {
        let id = recording.id
        let file: RecordingFile?
        do {
            file = try await store.read { db in try RecordingFile.fetchOne(db, key: id) }
        } catch {
            Self.logger.error("Recording file \(id, privacy: .public) could not be read: \(error, privacy: .public)")
            return nil
        }
        return ShownPeaks(
            recording, peaks: WaveformFile.localPeaks(file, recordingID: id, store: store), peaksRev: file?.peaksRev)
    }
}

/// The time played and the time left under the waveform. VoiceOver reads the time from the
/// scrubber instead.
private struct PlayingItemTimes: View {
    let audio: any AudioPlayback

    var body: some View {
        PlaybackTimes(elapsed: audio.elapsed, duration: audio.duration ?? 0)
            .font(.platform(.caption).monospacedDigit())
            .foregroundStyle(.textSecondary)
            .accessibilityHidden(true)
    }
}

/// The open button at the leading edge and `trailing` at the trailing edge, or `trailing` on a
/// line under the button where one line has no room for the button's whole label.
struct PlayingItemOpenRow<Trailing: View>: View {
    let player: PlayerModel
    var openButtonSize: ControlSize = .regular
    @ViewBuilder let trailing: Trailing

    @Environment(\.spacing) private var spacing

    var body: some View {
        OpenRowLayout(lineGap: spacing.rowLineGap) {
            PlayingItemOpenButton(player: player)
                .controlSize(openButtonSize)
            trailing
        }
    }
}

/// The first view at the leading edge and the rest at the trailing edge on one line, or the rest
/// on a line of their own under the first where one line has no room for the first view's
/// whole width. A layout rather than `ViewThatFits`, which measures a button by the size its label
/// answers with no width offered, its glyph alone, and so keeps the one line and cuts the words.
private struct OpenRowLayout: Layout {
    let lineGap: CGFloat

    private struct Measures {
        let lead: CGSize
        let trail: CGSize
        let gap: CGFloat
    }

    private func measures(_ subviews: Subviews) -> Measures {
        // An unbounded width, not an unspecified one: a button's label offered no width can
        // answer with its glyph alone.
        let lead = subviews.first?.sizeThatFits(ProposedViewSize(width: .infinity, height: nil)) ?? .zero
        let rest = Array(subviews.dropFirst())
        var trail = CGSize.zero
        for (index, view) in rest.enumerated() {
            let each = view.sizeThatFits(.unspecified)
            trail.width += each.width + (index > 0 ? Self.gap(rest[index - 1], view) : 0)
            trail.height = max(trail.height, each.height)
        }
        let gap = rest.first.map { Self.gap(subviews[0], $0) } ?? 0
        return Measures(lead: lead, trail: trail, gap: gap)
    }

    private static func gap(_ leading: LayoutSubview, _ trailing: LayoutSubview) -> CGFloat {
        leading.spacing.distance(to: trailing.spacing, along: .horizontal)
    }

    private func onOneLine(_ measures: Measures, width: CGFloat) -> Bool {
        measures.lead.width + measures.gap + measures.trail.width <= width
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let measures = measures(subviews)
        let oneLineWidth = measures.lead.width + measures.gap + measures.trail.width
        let width = proposal.width ?? oneLineWidth
        if onOneLine(measures, width: width) {
            return CGSize(width: width, height: max(measures.lead.height, measures.trail.height))
        }
        let lead = subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero
        return CGSize(width: width, height: lead.height + lineGap + measures.trail.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let first = subviews.first else { return }
        let measures = measures(subviews)
        let oneLine = onOneLine(measures, width: bounds.width)
        let lead = oneLine ? measures.lead : first.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        first.place(
            at: CGPoint(x: bounds.minX, y: oneLine ? bounds.midY : bounds.minY + lead.height / 2),
            anchor: .leading, proposal: ProposedViewSize(lead))
        var x = bounds.maxX - measures.trail.width
        let y = oneLine ? bounds.midY : bounds.minY + lead.height + lineGap + measures.trail.height / 2
        let rest = Array(subviews.dropFirst())
        for (index, view) in rest.enumerated() {
            if index > 0 { x += Self.gap(rest[index - 1], view) }
            let size = view.sizeThatFits(.unspecified)
            view.place(at: CGPoint(x: x, y: y), anchor: .leading, proposal: ProposedViewSize(size))
            x += size.width
        }
    }
}

/// Open Recording for a recording, or the link out to the provider's own page for a link that
/// has one. Opening the recording lowers the phone's full player.
struct PlayingItemOpenButton: View {
    let player: PlayerModel

    @Environment(\.openRecordingPage) private var openRecordingPage
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let item = player.item, item.kind == .recording {
            Button(FullPlayerText.openRecording, systemImage: "waveform") {
                player.isExpanded = false
                openRecordingPage?(item.id, tab: .listen, source: .player)
            }
            .buttonStyle(.tinted)
            .frame(minHeight: minimumTapTarget)
        } else if let link = player.item?.link, link.providerURL != nil {
            Button(PlayerBar.openIn(link.providerName), systemImage: "arrow.up.right") {
                player.openLinkInProvider { openURL($0) }
            }
            .buttonStyle(.tinted)
            .frame(minHeight: minimumTapTarget)
        }
    }
}
