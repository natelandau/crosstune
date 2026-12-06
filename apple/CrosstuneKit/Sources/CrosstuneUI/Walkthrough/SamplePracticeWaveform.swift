import CrosstuneDesign
import SwiftUI

/// The practice player's waveform with its playhead. Once `isLooping`, a bracket named for the
/// loop grows over its stretch, the bars inside turn the loop's color, and the playhead repeats
/// there. The loop takes the colors the recording screen draws a loop in.
struct SamplePracticeWaveform: View {
    let isLooping: Bool
    let playhead: PracticePlayhead
    /// Whether the playhead moves. It stands still before the page lands and under Reduce Motion.
    let isPlaying: Bool
    let reduceMotion: Bool

    @State private var width: CGFloat = 0

    @Environment(\.colorScheme) private var colorScheme

    private var span: ClosedRange<Double> { SamplePractice.repeatedSpan }
    private var loopColor: Color { Palette.loop(SamplePractice.repeatedLoopColor, scheme: colorScheme) }

    var body: some View {
        let loopWidth = width * (span.upperBound - span.lowerBound)
        let loopOffset = width * span.lowerBound
        let change = Motion.stateChange(phone: Motion.entrance, reduceMotion: reduceMotion)
        bars
            .overlay(alignment: .leading) {
                bracket
                    .frame(width: loopWidth)
                    .padding(.vertical, -WalkthroughLayout.loopBracketOverhang)
                    .scaleEffect(x: isLooping || reduceMotion ? 1 : Motion.loopBracketStartScale)
                    .opacity(isLooping ? 1 : 0)
                    .offset(x: loopOffset)
                    .animation(change, value: isLooping)
            }
            .overlay(alignment: .leading) { playheadLine }
            // The name hangs from the top of the loop's stretch, as the recording screen's tab does.
            .overlay(alignment: .topLeading) {
                LoopNameLabel(name: SamplePractice.repeatedLoop.name, color: loopColor)
                    .fixedSize()
                    .offset(
                        x: loopOffset + WalkthroughLayout.loopBracketEdgeWidth,
                        y: -WalkthroughLayout.loopBracketOverhang
                    )
                    .opacity(isLooping ? 1 : 0)
                    .animation(change, value: isLooping)
            }
            .padding(.top, WalkthroughLayout.loopBracketOverhang)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }

    /// Every bar in the unplayed color, with the loop's bars in its color over them, so the
    /// loop's bars fade to its color as it turns on.
    private var bars: some View {
        ZStack {
            Canvas { context, size in
                context.fill(Self.bars(in: size, within: nil), with: .color(Palette.textTertiary))
            }
            Canvas { [span, loopColor] context, size in
                context.fill(Self.bars(in: size, within: span), with: .color(loopColor))
            }
            .opacity(isLooping ? 1 : 0)
            .animation(Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion), value: isLooping)
        }
        .frame(height: WalkthroughLayout.practiceWaveformHeight)
    }

    private var bracket: some View {
        let edge = Rectangle().fill(loopColor).frame(width: WalkthroughLayout.loopBracketEdgeWidth)
        return Rectangle()
            .fill(Palette.loopTint(SamplePractice.repeatedLoopColor, scheme: colorScheme))
            .overlay(alignment: .leading) { edge }
            .overlay(alignment: .trailing) { edge }
            .clipShape(.rect(cornerRadius: WalkthroughLayout.loopBracketCornerRadius))
    }

    private var playheadLine: some View {
        TimelineView(.animation(paused: !isPlaying)) { timeline in
            Rectangle()
                .fill(Palette.playhead)
                .frame(width: WalkthroughLayout.practicePlayheadWidth)
                .padding(.vertical, -WalkthroughLayout.practicePlayheadOverhang)
                .offset(x: width * playhead.share(at: timeline.date) - WalkthroughLayout.practicePlayheadWidth / 2)
        }
    }

    /// The bars spread evenly across `size`. With `span`, only the bars inside it.
    private static func bars(in size: CGSize, within span: ClosedRange<Double>?) -> BarPath {
        BarPath.spread(
            levels: SamplePractice.levels, in: size, maxWidth: WalkthroughLayout.practiceWaveformBarWidth,
            gap: WaveformBars.barGap, within: span)
    }
}
