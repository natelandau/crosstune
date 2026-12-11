import SwiftUI

/// The time played and the time left on one line, under a scrubber. The time left shows only once
/// the length is known. The caller sets the font and color.
package struct PlaybackTimes: View {
    private let elapsed: TimeInterval
    private let duration: TimeInterval

    /// - Parameter duration: The length; 0 while it is unknown, which leaves out the time left.
    package init(elapsed: TimeInterval, duration: TimeInterval) {
        self.elapsed = elapsed
        self.duration = duration
    }

    package var body: some View {
        HStack {
            Text(ScrubDrag.clockText(elapsed))
            Spacer()
            if duration > 0 {
                Text(ScrubDrag.remainingText(elapsed, duration: duration))
            }
        }
    }
}
