import SwiftUI

extension View {
    /// Advance `step` through `timeline` once the page has landed, so an illustration's beats
    /// play from its arrival and stop when it leaves. Reduce Motion goes straight to the last
    /// step.
    func runsTimeline(_ timeline: WalkthroughTimeline, reduceMotion: Bool, step: Binding<Int>) -> some View {
        modifier(TimelineRunner(timeline: timeline, reduceMotion: reduceMotion, step: step))
    }
}

struct TimelineRunner: ViewModifier {
    let timeline: WalkthroughTimeline
    let reduceMotion: Bool
    @Binding var step: Int

    @Environment(\.walkthroughPageLanded) private var landed

    func body(content: Content) -> some View {
        content.task(id: landed) {
            guard landed else { return }
            guard !reduceMotion else {
                step = timeline.steps.count
                return
            }
            step = 0
            let start = ContinuousClock.now
            for (index, offset) in timeline.steps.enumerated() {
                // A false return means the page left the screen.
                guard await motionPause(until: start + offset) else { return }
                step = index + 1
            }
        }
    }
}
