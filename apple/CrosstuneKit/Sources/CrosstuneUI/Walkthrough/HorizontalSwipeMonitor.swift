import SwiftUI

extension View {
    /// Call `action` when a two-finger trackpad swipe in this view's window pages forward or
    /// back. Scroll events pass on unchanged, so a scroll view inside still scrolls. Does nothing
    /// on iPhone and iPad, which page with a drag.
    func onHorizontalSwipe(_ action: @escaping @MainActor (HorizontalSwipeTracker.Direction) -> Void) -> some View {
        #if os(macOS)
            background { HorizontalSwipeMonitor(action: action) }
        #else
            self
        #endif
    }
}

#if os(macOS)
    /// Pages from the app's scroll events aimed at the window the view sits in, so a sheet or
    /// another window never pages the view. Every event passes on unchanged.
    struct HorizontalSwipeMonitor: View {
        /// Holds the gesture's travel between events; a view's value cannot.
        private final class TrackerBox {
            var tracker = HorizontalSwipeTracker()
        }

        let action: @MainActor (HorizontalSwipeTracker.Direction) -> Void
        @State private var box = TrackerBox()

        var body: some View {
            ScrollWheelMonitor(isEnabled: true, watchesWholeWindow: true) { wheel in
                // A throw's momentum events would page again after the fingers lift.
                guard wheel.momentumPhase.isEmpty, let phase = Self.phase(of: wheel) else { return false }
                // With natural scrolling the deltas follow the fingers; without it they are
                // reversed. Undo the reversal so a leftward swipe always pages forward.
                let sign: Double = wheel.isDirectionInvertedFromDevice ? 1 : -1
                if let direction = box.tracker.scrolled(
                    deltaX: sign * wheel.deltaX, deltaY: wheel.deltaY, phase: phase)
                {
                    action(direction)
                }
                return false
            }
        }

        /// Map a trackpad scroll's phase to the tracker's, or return nil for a mouse wheel,
        /// which has no phase and never pages.
        private static func phase(of wheel: ScrollWheel) -> HorizontalSwipeTracker.Phase? {
            if wheel.phase.contains(.began) { return .began }
            if wheel.phase.contains(.changed) { return .changed }
            if wheel.phase.contains(.ended) || wheel.phase.contains(.cancelled) { return .ended }
            return nil
        }
    }
#endif
