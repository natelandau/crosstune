#if os(macOS)
    import SwiftUI

    final class ScrollWheelMonitorView: NSView {
        var onScroll: (@MainActor (ScrollWheel) -> Bool)?
        var isEnabled = false
        var watchesWholeWindow = false
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopWatching()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated { self?.scroll(event) ?? false } ? nil : event
            }
        }

        func stopWatching() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func scroll(_ event: NSEvent) -> Bool {
            let location = convert(event.locationInWindow, from: nil)
            guard isEnabled, let window, event.window === window, watchesWholeWindow || bounds.contains(location),
                let onScroll
            else {
                return false
            }
            // A mouse wheel reports lines rather than points.
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
            return onScroll(
                ScrollWheel(
                    deltaX: Double(event.scrollingDeltaX * scale), deltaY: Double(event.scrollingDeltaY * scale),
                    control: event.modifierFlags.contains(.control), phase: event.phase,
                    momentumPhase: event.momentumPhase,
                    isDirectionInvertedFromDevice: event.isDirectionInvertedFromDevice,
                    x: Double(location.x)))
        }
    }
#endif
