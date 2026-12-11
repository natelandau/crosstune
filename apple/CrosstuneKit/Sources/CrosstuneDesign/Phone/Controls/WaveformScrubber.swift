import SwiftUI

/// A recording's whole waveform as a scrubber, with the playhead. A touch seeks there and a drag
/// carries playback along. VoiceOver reads it as a slider that steps by
/// ``WaveformView/seekStep``. With no peaks yet it is the plain timeline bar.
package struct WaveformScrubber: View {
    private let peaks: ShownPeaks?
    private let isPlaying: Bool
    private let position: () -> Duration
    private let spokenPosition: () -> Duration
    private let duration: Duration
    private let played: Color
    private let unplayed: Color
    private let bands: [WaveformBand]
    private let name: String
    private let onSeek: (_ fraction: Double) -> Void
    private let onStep: (_ forward: Bool) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var width: CGFloat = 0

    /// - Parameters:
    ///   - isPlaying: While true the playhead redraws every frame, reading `position` each time,
    ///     so it runs on between the few position reports a player makes each second.
    ///   - position: The playhead's time, read on each frame.
    ///   - spokenPosition: The time VoiceOver reads, to the whole second. Read apart from the
    ///     waveform, so a new position rebuilds only the spoken value.
    ///   - name: What VoiceOver calls the scrubber.
    ///   - onSeek: A touch or drag, as a fraction of the whole length.
    ///   - onStep: A VoiceOver swipe, forward or back.
    package init(
        peaks: ShownPeaks?, isPlaying: Bool, position: @escaping () -> Duration,
        spokenPosition: @escaping () -> Duration,
        duration: Duration, played: Color, unplayed: Color, bands: [WaveformBand] = [], name: String,
        onSeek: @escaping (_ fraction: Double) -> Void, onStep: @escaping (_ forward: Bool) -> Void
    ) {
        self.peaks = peaks
        self.isPlaying = isPlaying
        self.position = position
        self.spokenPosition = spokenPosition
        self.duration = duration
        self.played = played
        self.unplayed = unplayed
        self.bands = bands
        self.name = name
        self.onSeek = onSeek
        self.onStep = onStep
    }

    package var body: some View {
        TimelineView(.animation(paused: !isPlaying)) { _ in
            WaveformView(
                size: .scrubber, peaks: peaks, whileMissing: .timelineBar, position: position(),
                duration: duration, played: played, unplayed: unplayed, bands: bands)
        }
        // Outside the timeline, so a frame of playback never rebuilds them.
        .accessibilityElement()
        .accessibilityLabel(name)
        .modifier(SpokenPosition(position: spokenPosition, duration: duration))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onStep(true)
            case .decrement: onStep(false)
            @unknown default: break
            }
        }
        .contentShape(.rect)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .jumpScrub(width: width, isEnabled: isEnabled, onSeek: onSeek)
    }
}

/// The scrubber's VoiceOver value, in a modifier of its own so the reads of the position that it
/// makes rebuild only the value.
private struct SpokenPosition: ViewModifier {
    let position: () -> Duration
    let duration: Duration

    func body(content: Content) -> some View {
        content.accessibilityValue(WaveformView.valueText(position: position(), duration: duration))
    }
}
