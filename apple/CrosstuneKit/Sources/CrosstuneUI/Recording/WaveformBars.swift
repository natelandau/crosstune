import CrosstuneDesign
import SwiftUI

/// The levels behind the live waveform. Scrolling keeps the newest level last, so it draws at
/// the trailing edge; fixed keeps one slot per bar and overwrites them in turn, so the level
/// shows without horizontal travel, as Reduce Motion asks.
struct WaveformBars: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        case scrolling
        case fixed
    }

    let mode: Mode
    private(set) var levels: [Float] = []
    /// The fixed slot the next level is written to.
    private(set) var cursor = 0

    init(mode: Mode) {
        self.mode = mode
    }

    /// How many bars fit across `width`.
    static func count(forWidth width: CGFloat) -> Int {
        WaveformView.liveBarCount(forWidth: width)
    }

    mutating func push(_ level: Float, capacity: Int) {
        guard capacity > 0 else { return }
        switch mode {
        case .scrolling:
            levels.append(level)
            if levels.count > capacity { levels.removeFirst(levels.count - capacity) }
        case .fixed:
            // A resize changes the slot count; keep what still fits and restart the cursor inside it.
            if levels.count != capacity {
                levels = (0..<capacity).map { $0 < levels.count ? levels[$0] : 0 }
                cursor %= capacity
            }
            levels[cursor] = level
            cursor = (cursor + 1) % capacity
        }
    }
}
