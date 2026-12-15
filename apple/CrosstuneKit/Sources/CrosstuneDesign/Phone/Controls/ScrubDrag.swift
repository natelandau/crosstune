import CoreGraphics
import Foundation
import SwiftUI

#if os(iOS)
    import UIKit
#endif

/// The arithmetic of a relative scrub: where a drag puts the position, how slowly it moves
/// while the finger is below the track, and how the time left is written.
package enum ScrubDrag {
    /// How far below the track the finger must be before the scrub slows to half speed.
    package static let halfSpeedDistance: CGFloat = 40
    /// How far below the track the finger must be before the scrub slows to quarter speed.
    package static let quarterSpeedDistance: CGFloat = 100

    /// The share of the finger's travel that moves the position, given how far below the
    /// track the finger is.
    package static func rate(verticalDistance: CGFloat) -> Double {
        if verticalDistance < halfSpeedDistance { return 1 }
        if verticalDistance <= quarterSpeedDistance { return 0.5 }
        return 0.25
    }

    /// The share of a whole-recording track `width` wide at `x`, held inside the track, for a
    /// drag that jumps the position to the finger; nil before the width is known.
    package static func fraction(atX x: CGFloat, width: CGFloat) -> Double? {
        guard width > 0 else { return nil }
        return min(max(Double(x / width), 0), 1)
    }

    /// The position after a drag of `dx` across a track `width` wide, counted from `start` so a
    /// touch alone never moves it, and held inside the recording.
    package static func position(
        from start: Double, dx: CGFloat, dy: CGFloat, width: CGFloat, duration: Double
    ) -> Double {
        guard width > 0 else { return start }
        let traveled = Double(dx / width) * duration * rate(verticalDistance: max(0, dy))
        return min(max(start + traveled, 0), duration)
    }

    /// One drag in progress. Each move adds only the finger's new travel at the current rate, so
    /// sliding down to a slower rate never re-scales travel already made.
    package struct Tracker {
        /// The position the drag has reached.
        package private(set) var position: Double
        private var lastDx: CGFloat = 0

        package init(start: Double) { position = start }

        @discardableResult
        package mutating func move(dx: CGFloat, dy: CGFloat, width: CGFloat, duration: Double) -> Double {
            position = ScrubDrag.position(
                from: position, dx: dx - lastDx, dy: dy, width: width, duration: duration)
            lastDx = dx
            return position
        }
    }

    /// Whether a drag that has moved `translation` scrubs a whole-recording track: only when it
    /// moved farther sideways than up or down, so a mostly vertical drag scrolls the page around
    /// the track instead.
    package static func scrubs(translation: CGSize) -> Bool {
        abs(translation.width) > abs(translation.height)
    }

    /// `position` moved `step` seconds, held inside the recording.
    package static func stepped(_ position: Double, by step: Double, duration: Double) -> Double {
        min(max(0, position + step), duration)
    }

    /// Where an arrow key or a VoiceOver adjust moves `position`: `step` seconds, held inside the
    /// recording, or nil while its length is unknown, so a step never seeks to the start.
    package static func keyStepped(_ position: Double, by step: Double, duration: Double) -> Double? {
        duration > 0 ? stepped(position, by: step, duration: duration) : nil
    }

    /// A position as `m:ss`, or `h:mm:ss` past an hour.
    package static func clockText(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        let (hours, rest) = total.quotientAndRemainder(dividingBy: 3600)
        let (minutes, secs) = rest.quotientAndRemainder(dividingBy: 60)
        let tail = "\(secs < 10 ? "0" : "")\(secs)"
        guard hours > 0 else { return "\(minutes):\(tail)" }
        return "\(hours):\(minutes < 10 ? "0" : "")\(minutes):\(tail)"
    }

    /// A position as VoiceOver reads it: "0:42 of 3:10", or the position alone while the
    /// length is unknown.
    package static func positionText(_ position: Double, duration: Double) -> String {
        duration > 0 ? "\(clockText(position)) of \(clockText(duration))" : clockText(position)
    }

    /// The time left behind a true minus sign, rounded up so it reaches zero only at the end.
    package static func remainingText(_ elapsed: Double, duration: Double) -> String {
        "\u{2212}" + clockText(max(0, duration - elapsed).rounded(.up))
    }
}

/// Seeks a whole-recording track `width` wide to the share under a tap, and follows a mostly
/// sideways drag. A mostly vertical drag is left to the scroll view around the track, so the
/// page still scrolls from it.
private struct JumpScrub: ViewModifier {
    let width: CGFloat
    let isEnabled: Bool
    let onSeek: (_ fraction: Double) -> Void

    #if os(macOS)
        /// Whether the drag under way scrubs, settled by its first movement; nil before it moves.
        @GestureState private var dragScrubs: Bool?
    #endif

    func body(content: Content) -> some View {
        content
            .onTapGesture { location in
                guard isEnabled else { return }
                seek(toX: location.x)
            }
            #if os(iOS)
                .gesture(SidewaysPan(isEnabled: isEnabled, onMove: seek(toX:)))
            #else
                .simultaneousGesture(
                    DragGesture(minimumDistance: ControlMetrics.dragThreshold)
                        .updating($dragScrubs) { value, scrubs, _ in
                            if scrubs == nil { scrubs = ScrubDrag.scrubs(translation: value.translation) }
                            if scrubs == true { seek(toX: value.location.x) }
                        },
                    including: isEnabled ? .all : .none)
            #endif
    }

    private func seek(toX x: CGFloat) {
        if let fraction = ScrubDrag.fraction(atX: x, width: width) { onSeek(fraction) }
    }
}

#if os(iOS)
    /// A pan that begins only on a mostly sideways drag. A SwiftUI drag cannot give a touch back
    /// once it starts, so inside a scroll view it would keep vertical drags from scrolling; this
    /// pan fails at once on a vertical drag and the scroll view takes it.
    private struct SidewaysPan: UIGestureRecognizerRepresentable {
        let isEnabled: Bool
        /// The finger's x in the track, on each move of the pan.
        let onMove: @MainActor (_ x: CGFloat) -> Void

        func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
            let pan = UIPanGestureRecognizer()
            pan.delegate = context.coordinator
            return pan
        }

        func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
            recognizer.isEnabled = isEnabled
        }

        func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

        func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
            switch recognizer.state {
            case .began, .changed: onMove(context.converter.localLocation.x)
            default: break
            }
        }

        final class Coordinator: NSObject, UIGestureRecognizerDelegate {
            func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
                guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
                let translation = pan.translation(in: pan.view)
                return ScrubDrag.scrubs(translation: CGSize(width: translation.x, height: translation.y))
            }

            /// The scroll view waits for this pan to fail, so a sideways scrub never also scrolls
            /// the page.
            func gestureRecognizer(
                _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
            ) -> Bool { other.view is UIScrollView && other is UIPanGestureRecognizer }
        }
    }
#endif

extension View {
    /// Makes this a whole-recording track `width` wide that seeks to the share of it under a tap
    /// or a sideways drag, passed to `onSeek`. Use it on a track inside a scroll view, which
    /// keeps its vertical drags.
    package func jumpScrub(width: CGFloat, isEnabled: Bool, onSeek: @escaping (_ fraction: Double) -> Void)
        -> some View
    {
        modifier(JumpScrub(width: width, isEnabled: isEnabled, onSeek: onSeek))
    }
}
