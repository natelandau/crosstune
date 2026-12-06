#if os(iOS)
    import CrosstuneDesign
    import CrosstuneRecordingActivity
    import SwiftUI

    /// The recording page's drawing, in two phases. The recorder presses its own record button,
    /// draws a live waveform under a running timer, and stops. The saved recording then rises in
    /// its place: its row, a map with a pin dropping on where it was played, its players, and the
    /// linked tune, which is chosen a moment later.
    ///
    /// The panel's fill is the tune's card, carried in from the everything page and on to the
    /// practice page.
    struct RecordingIllustration: View {
        private let cardNamespace: Namespace.ID
        private let reduceMotion: Bool

        /// The step of `WalkthroughTimeline.recording` reached. Starts at the end under Reduce
        /// Motion, so the page opens on its end state.
        @State private var step: Int
        /// When the recorder started, so the timer and the waveform read from elapsed time.
        @State private var recordingStart: Date?
        /// Whether the record button shows its stop square. Turns on once the button's press ends.
        @State private var showsStop = false
        /// Whether the record button is pressed in.
        @State private var isPressed = false

        @Environment(\.spacing) private var spacing

        init(cardNamespace: Namespace.ID, reduceMotion: Bool) {
            self.cardNamespace = cardNamespace
            self.reduceMotion = reduceMotion
            _step = State(initialValue: reduceMotion ? WalkthroughTimeline.recording.steps.count : 0)
        }

        private var progress: RecordingProgress { RecordingProgress(timelineStep: step) }

        var body: some View {
            WalkthroughCardStage(cardNamespace: cardNamespace) { contents }
                .runsTimeline(.recording, reduceMotion: reduceMotion, step: $step)
                .onChange(of: progress.phase) { _, phase in
                    switch phase {
                    case .ready: resetRecorder()
                    case .recording: startRecording()
                    case .saved: break
                    }
                }
                .illustrationImage(WalkthroughCopy.recordingIllustration)
        }

        /// The saved recording sets the panel's size, so the recorder and the saved recording
        /// share one frame and the page never resizes between them.
        private var contents: some View {
            let progress = progress
            let isSaved = progress.phase == .saved
            return SavedRecording(isSaved: isSaved, isTuneLinked: progress.isTuneLinked, reduceMotion: reduceMotion)
                .overlay {
                    recorder(phase: progress.phase)
                        .opacity(isSaved ? 0 : 1)
                        .animation(Motion.stateChange(phone: Motion.exit, reduceMotion: reduceMotion), value: isSaved)
                }
                .padding(spacing(14))
        }

        private func recorder(phase: RecordingPhase) -> some View {
            let isRecording = phase == .recording
            return VStack(spacing: spacing(18)) {
                Text(RecordSheetModel.title)
                    .font(.platform(.subheadline).weight(.semibold))
                    .foregroundStyle(.textSecondary)
                    .padding(.top, spacing(6))
                    .frame(maxHeight: .infinity, alignment: .top)
                TimelineView(.animation(paused: !isRecording)) { timeline in
                    let elapsed = recordingStart.map { timeline.date.timeIntervalSince($0) } ?? 0
                    VStack(spacing: spacing(18)) {
                        SampleLiveWaveform(recorded: SampleLiveWaveform.wholeIntervals(of: elapsed))
                        timer(elapsed: elapsed, isRecording: isRecording)
                    }
                }
                SampleRecordButton(showsStop: showsStop, isPressed: isPressed)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }

        private func timer(elapsed: TimeInterval, isRecording: Bool) -> some View {
            let shown = min(elapsed, SampleNewRecording.length.seconds)
            return HStack(spacing: spacing(8)) {
                Image(systemName: "circle.fill")
                    .font(.platform(.caption2))
                    .foregroundStyle(Palette.record)
                    .symbolEffect(.pulse, options: .repeating, isActive: isRecording && !reduceMotion)
                    .opacity(isRecording ? 1 : 0)
                    .animation(Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion), value: isRecording)
                Text(RecordingActivityText.duration(ofSeconds: shown))
                    .font(.platform(.title).weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText(countsDown: false))
                    .animation(
                        Motion.stateChange(phone: Motion.digitChange, reduceMotion: reduceMotion),
                        value: RecordingActivityText.duration(ofSeconds: shown))
            }
        }

        /// Put the recorder back at rest, for a page that lands again and replays its timeline.
        private func resetRecorder() {
            recordingStart = nil
            showsStop = false
        }

        /// Press the record button in, then let it spring back as its dot becomes the stop square.
        private func startRecording() {
            recordingStart = .now
            // Reduce Motion can turn on while the timeline runs, so the press is skipped here too.
            guard !reduceMotion else {
                showsStop = true
                return
            }
            withAnimation(Motion.press, completionCriteria: .logicallyComplete) {
                isPressed = true
            } completion: {
                withAnimation(Motion.spring) {
                    isPressed = false
                    showsStop = true
                }
            }
        }
    }
#endif
