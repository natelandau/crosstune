#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The saved recording, top to bottom: its row, the map of where it was played, and its
    /// players and linked tune. Each piece rises in turn once `isSaved`.
    struct SavedRecording: View {
        let isSaved: Bool
        let isTuneLinked: Bool
        let reduceMotion: Bool

        @Environment(\.spacing) private var spacing

        var body: some View {
            VStack(spacing: spacing(10)) {
                recordingRow
                    .modifier(rise(order: 0))
                SavedRecordingMap(isSaved: isSaved, reduceMotion: reduceMotion)
                VStack(spacing: 0) {
                    playersRow
                    Rectangle().fill(Palette.border).frame(height: 1)
                    LinkedTuneRow(isLinked: isTuneLinked, reduceMotion: reduceMotion)
                        .modifier(rise(order: 4))
                }
                .background { SampleCardPanel() }
                .modifier(rise(order: 3))
            }
        }

        private var recordingRow: some View {
            HStack(spacing: spacing(10)) {
                Image(systemName: "play.fill")
                    .font(.platform(.caption))
                    .foregroundStyle(Palette.onAccentFill)
                    .frame(width: WalkthroughLayout.playDiscSize, height: WalkthroughLayout.playDiscSize)
                    .background(Palette.accentFill, in: .circle)
                VStack(alignment: .leading, spacing: spacing(4)) {
                    HStack {
                        Text(SampleNewRecording.title)
                            .contentMask()
                            .font(.platform(.subheadline).weight(.semibold))
                            .lineLimit(1)
                        Spacer(minLength: spacing(8))
                        Text(SampleNewRecording.lengthText)
                            .font(.platform(.subheadline))
                            .monospacedDigit()
                            .foregroundStyle(.textSecondary)
                    }
                    SampleSavedWaveform()
                }
            }
            .modifier(SampleControlPanel())
        }

        private var playersRow: some View {
            HStack(spacing: spacing(10)) {
                Text(RecordingPageCopy.players)
                    .font(.platform(.footnote))
                    .foregroundStyle(.textSecondary)
                HStack(spacing: spacing(6)) {
                    ForEach(SampleNewRecording.players, id: \.name) { player in
                        SamplePlayerChip(player: player)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(spacing(12))
        }

        private func rise(order: Int) -> SampleRise {
            SampleRise(order: order, isShown: isSaved, reduceMotion: reduceMotion)
        }
    }
#endif
