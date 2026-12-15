import CrosstuneDesign
import SwiftUI

/// Listen's stage in the recording page's player, which every page opens on: the whole
/// recording as a scrubber with a mark for each loop.
struct ListenStage: View {
    let model: PracticeModel
    let peaks: ShownPeaks?
    let disabledReason: String?

    /// The gap between the scrubber and its loop marks.
    static let marksGap: CGFloat = 4

    var body: some View {
        let marked = model.markedLoops
        let repeatingID = model.isRepeating ? model.selectedID : nil
        VStack(spacing: Self.marksGap) {
            ListenScrubber(
                model: model, peaks: peaks, repeatingLoop: repeatingID.flatMap { id in marked.first { $0.id == id } }
            )
            .fillsPlayerStage()
            LoopMarksView(
                loops: marked, lengthMs: Int(model.lengthMs), repeatingID: repeatingID,
                onTap: { model.toggleRepeat(loopID: $0) }
            )
            // Laid out again only when a loop, the length, or the repeating loop changes.
            .equatable()
        }
        .dimmedWhenDisabled(disabledReason != nil)
    }
}

/// The line naming Listen's repeating loop, with a button that stops it.
struct ListenRepeating: View {
    let model: PracticeModel
    let disabledReason: String?

    var body: some View {
        ZStack {
            // An unseen line holds the slot at the line's own height at every text size, and
            // at least a touch target's, so nothing below moves as a loop starts or stops
            // repeating.
            RepeatingLine(name: "", color: 0, onStop: {})
                .hidden()
            if let loop = model.repeatingLineLoop {
                RepeatingLine(name: model.name(loop), color: loop.color, onStop: model.stopRepeating)
                    .dimmedWhenDisabled(disabledReason != nil)
            }
        }
        .frame(maxWidth: .infinity, minHeight: minimumTapTarget)
    }
}

/// The whole trimmed recording, its played bars in the accent, with the playhead. A touch seeks
/// there and a drag carries playback along, as on the overview strip. VoiceOver reads it as a
/// slider. With no waveform yet it is the plain timeline bar. The repeating loop's part takes
/// its loop's tint.
struct ListenScrubber: View {
    let model: PracticeModel
    let peaks: ShownPeaks?
    /// The loop repeating, whose part of the scrubber takes its tint.
    let repeatingLoop: LoopMarksView.Loop?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        WaveformScrubber(
            peaks: peaks, isPlaying: model.isPlaying,
            position: { .milliseconds(model.shownCenterMs(at: model.clock())) },
            spokenPosition: { .seconds(model.centerMs / 1000) }, duration: .milliseconds(model.lengthMs),
            played: Palette.accent, unplayed: Wave.unplayed, bands: repeatingBand.map { [$0] } ?? [],
            name: PracticeText.waveform, onSeek: { model.overviewSeek(toFraction: $0) },
            onStep: { model.seek(byMs: $0 ? Self.stepMs : -Self.stepMs) }
        )
        .onChange(of: model.player.audio.elapsed, initial: true) { _, elapsed in model.noteElapsed(elapsed) }
    }

    /// The repeating loop's part of the scrubber in its loop's tint, under the bars.
    private var repeatingBand: WaveformBand? {
        repeatingLoop.map { loop in
            WaveformBand(
                startMs: Double(loop.startMs), endMs: Double(loop.endMs),
                color: Palette.loopTint(loop.color, scheme: colorScheme), behindBars: true)
        }
    }

    /// How far a VoiceOver swipe moves the playhead.
    private static let stepMs = Int64(WaveformView.seekStep * 1000)
}

/// The time played and the time left under the scrubber, small, at its two ends, or why the
/// player cannot be used yet. VoiceOver reads the time from the scrubber instead.
struct ListenTimes: View {
    let model: PracticeModel
    let disabledReason: String?

    var body: some View {
        if let disabledReason {
            Text(disabledReason)
                .font(.platform(.subheadline).weight(.semibold))
                .foregroundStyle(.textSecondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity)
                .controlsColumn()
        } else {
            TimelineView(.animation(minimumInterval: 0.1, paused: !model.isPlaying)) { _ in
                PlaybackTimes(
                    elapsed: model.shownCenterMs(at: model.clock()) / 1000, duration: Double(model.lengthMs) / 1000
                )
                #if os(macOS)
                    .font(MacStyle.secondary)
                #else
                    .font(.caption.weight(.semibold))
                #endif
                .monospacedDigit()
                .foregroundStyle(.textSecondary)
            }
            .accessibilityHidden(true)
        }
    }
}
