import SwiftUI

/// A waveform under its ``RangeHandles``, layered in one order on every screen. Where the
/// handles draw the span's wash and dim the rest, the playhead sits over them, so it reads at
/// full strength outside the span. Where they draw neither, as on the Mac, the waveform washes
/// the span itself and the playhead sits under the handles.
package struct WaveformStage<Waveform: View, Marks: View, Handles: View, Playhead: View>: View {
    private let waveform: Waveform
    private let marks: Marks
    private let handles: Handles
    private let playhead: Playhead

    /// - Parameters:
    ///   - waveform: The bars, told whether to wash the span themselves.
    ///   - marks: What sits over the bars and under the handles, such as loop name tabs.
    ///   - handles: The span's range handles.
    ///   - playhead: The playhead line, which takes no touch or VoiceOver focus here.
    package init(
        @ViewBuilder waveform: (_ washesSpan: Bool) -> Waveform, @ViewBuilder marks: () -> Marks,
        @ViewBuilder handles: () -> Handles, @ViewBuilder playhead: () -> Playhead
    ) {
        self.waveform = waveform(!RangeHandles.drawsWash)
        self.marks = marks()
        self.handles = handles()
        self.playhead = playhead()
    }

    package var body: some View {
        ZStack(alignment: .topLeading) {
            waveform
            if !RangeHandles.drawsWash { playheadLayer }
            marks
            handles
            if RangeHandles.drawsWash {
                playheadLayer
                    // Over a raised mark, such as the selected loop's tab, too.
                    .zIndex(2)
            }
        }
    }

    private var playheadLayer: some View {
        playhead
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The playhead line at `fraction` of the view's width, held inside it, and left out while the
/// fraction falls outside the view.
package struct WaveformPlayhead: View {
    private let fraction: CGFloat

    package init(fraction: CGFloat) {
        self.fraction = fraction
    }

    package var body: some View {
        Canvas { [fraction] context, size in
            guard (0...1).contains(fraction) else { return }
            let x = min(max(0, fraction * size.width - 1), size.width - 2)
            context.fillPlayhead(CGRect(x: x, y: 0, width: 2, height: size.height))
        }
    }
}
