#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The practice page's drawing: a player for the followed tune's recording with its playhead
    /// moving. Its speed, pitch, and loops controls rise in, then the speed slows, the pitch
    /// rises, and the B part loop turns on, with the playhead repeating inside it.
    ///
    /// The card's fill is the tune's card, carried in from the recording page.
    struct PracticeIllustration: View {
        private let cardNamespace: Namespace.ID
        private let reduceMotion: Bool

        /// The step of `WalkthroughTimeline.practice` reached. Starts at the end under Reduce
        /// Motion, so the page opens on its end state.
        @State private var step: Int
        /// The playhead stands at the start until the page lands, and under Reduce Motion stands
        /// at the loop's start.
        @State private var playhead: PracticePlayhead

        @Environment(\.spacing) private var spacing
        @Environment(\.walkthroughPageLanded) private var landed

        init(cardNamespace: Namespace.ID, reduceMotion: Bool) {
            self.cardNamespace = cardNamespace
            self.reduceMotion = reduceMotion
            _step = State(initialValue: reduceMotion ? WalkthroughTimeline.practice.steps.count : 0)
            _playhead = State(initialValue: .still(at: reduceMotion ? SamplePractice.repeatedSpan.lowerBound : 0))
        }

        private var progress: PracticeProgress { PracticeProgress(timelineStep: step) }

        /// What sets the playhead's pace and range, so it changes them as each beat lands.
        private struct PlaybackSettings: Equatable {
            let isLanded: Bool
            let speedPercent: Int
            let isLooping: Bool
        }

        var body: some View {
            WalkthroughCardStage(cardNamespace: cardNamespace) { contents(progress) }
                .runsTimeline(.practice, reduceMotion: reduceMotion, step: $step)
                .onChange(
                    of: PlaybackSettings(
                        isLanded: landed, speedPercent: progress.speedPercent, isLooping: progress.isLooping),
                    initial: true
                ) { _, settings in
                    guard settings.isLanded, !reduceMotion else { return }
                    playhead = playhead.moving(
                        at: .now, speedPercent: settings.speedPercent, sweep: Motion.illustrationSweep,
                        loop: settings.isLooping ? SamplePractice.repeatedSpan : nil)
                }
                .illustrationImage(WalkthroughCopy.practiceIllustration)
        }

        private func contents(_ progress: PracticeProgress) -> some View {
            VStack(spacing: spacing(10)) {
                player(progress)
                SampleSpeedControl(percent: progress.speedPercent, reduceMotion: reduceMotion)
                    .modifier(rise(order: 0, progress: progress))
                SamplePitchControl(semitones: progress.semitones, reduceMotion: reduceMotion)
                    .modifier(rise(order: 1, progress: progress))
                SampleLoopsControl(isLooping: progress.isLooping, reduceMotion: reduceMotion)
                    .modifier(rise(order: 2, progress: progress))
            }
            .padding(spacing(16))
        }

        /// The recording's row, playing, over its waveform.
        private func player(_ progress: PracticeProgress) -> some View {
            VStack(spacing: spacing(12)) {
                HStack(spacing: spacing(10)) {
                    Image(systemName: "pause.fill")
                        .font(.platform(.caption))
                        .foregroundStyle(Palette.onAccentFill)
                        .frame(width: WalkthroughLayout.playDiscSize, height: WalkthroughLayout.playDiscSize)
                        .background(Palette.accentFill, in: .circle)
                    VStack(alignment: .leading, spacing: spacing.rowLineGap) {
                        Text(WalkthroughSample.featured.name)
                            .contentMask()
                            .font(.platform(.subheadline).weight(.bold))
                        Text(SamplePractice.title)
                            .contentMask()
                            .font(.platform(.footnote))
                            .foregroundStyle(.textSecondary)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(progress.lengthText)
                        .font(.platform(.footnote))
                        .monospacedDigit()
                        .foregroundStyle(.textSecondary)
                        .contentTransition(.numericText(countsDown: false))
                        .animation(
                            Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion),
                            value: progress.lengthText)
                }
                SamplePracticeWaveform(
                    isLooping: progress.isLooping, playhead: playhead, isPlaying: landed && !reduceMotion,
                    reduceMotion: reduceMotion)
            }
            .modifier(SampleControlPanel())
        }

        /// The timeline spaces the controls apart, so each rises with no delay of its own.
        private func rise(order: Int, progress: PracticeProgress) -> SampleRise {
            SampleRise(
                distance: Motion.controlRise, isShown: progress.controlsShown > order, reduceMotion: reduceMotion)
        }
    }
#endif
