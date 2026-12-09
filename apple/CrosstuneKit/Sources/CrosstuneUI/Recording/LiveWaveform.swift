import CrosstuneAudio
import CrosstuneDesign
import CrosstuneRecording
import Foundation
import SwiftUI

/// Feeds a recorder's levels onto the bars at the rate they were measured. Levels arrive a
/// buffer's worth at a time; drawing them one frame at a time lets the waveform glide rather
/// than jump by each buffer.
final class WaveformFeed {
    static let rate = Double(InputLevels.perSecond)
    /// The most levels left waiting, a quarter second, so the bars never trail the sound.
    static let maximumQueued = InputLevels.perSecond / 4

    private(set) var bars: WaveformBars
    private var queue: [Float] = []
    private var newLevels = NewLevels()
    /// The moment the bars are drawn up to; nil until the first frame.
    private var drawnTo: TimeInterval?

    init(mode: WaveformBars.Mode) {
        bars = WaveformBars(mode: mode)
    }

    /// Takes the levels a recorder has measured since the last call. `levels` is its recent
    /// window, newest last, and `total` how many it has measured in all.
    func receive(_ levels: [Float], total: Int) {
        queue.append(contentsOf: newLevels.take(levels, total: total))
    }

    /// Draws the levels due by `time` onto `capacity` bars.
    func advance(to time: TimeInterval, capacity: Int) {
        let behind = queue.count - Self.maximumQueued
        if behind > 0 { push(behind, capacity: capacity) }
        guard let drawnTo else {
            drawnTo = time
            return
        }
        // Rounded, since display frames land a hair either side of a level's slot.
        let due = Int(((time - drawnTo) * Self.rate).rounded())
        push(min(due, queue.count), capacity: capacity)
        // With nothing waiting there is nothing to catch up on, so the time does not bank.
        self.drawnTo = queue.isEmpty ? time : drawnTo + Double(due) / Self.rate
    }

    private func push(_ count: Int, capacity: Int) {
        guard count > 0 else { return }
        for level in queue.prefix(count) { bars.push(level, capacity: capacity) }
        queue.removeFirst(count)
    }
}

/// The bars of one recording, for either way they move.
@MainActor
final class WaveformFeeds {
    let scrolling = WaveformFeed(mode: .scrolling)
    let fixed = WaveformFeed(mode: .fixed)
}

/// The live level waveform of a recording: bars that scroll in from the right, or under Reduce
/// Motion stay in place and change height. It holds still while `paused`.
struct LiveWaveform: View {
    static let height: CGFloat = 128

    /// Read here rather than by the sheet, so each new buffer of levels redraws only the bars.
    let recorder: Recorder
    let feeds: WaveformFeeds
    let paused: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0

    var body: some View {
        let feed = reduceMotion ? feeds.fixed : feeds.scrolling
        let levels = recorder.levels
        let levelCount = recorder.levelCount
        TimelineView(.animation(paused: paused)) { timeline in
            // Advanced as each frame lays out; before the width is known no bar has a slot.
            let _ = feed.receive(levels, total: levelCount)
            let _ =
                width > 0
                ? feed.advance(
                    to: timeline.date.timeIntervalSinceReferenceDate, capacity: WaveformBars.count(forWidth: width))
                : ()
            WaveformView(
                size: .live(levels: feed.bars.levels, scrolls: feed.bars.mode == .scrolling), levels: nil,
                position: .zero, duration: .zero,
                played: Palette.record, unplayed: Palette.record
            )
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .accessibilityHidden(true)
    }
}
