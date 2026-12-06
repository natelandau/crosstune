#if os(macOS)
    import SwiftUI

    /// Hands each scroll over the view it backs to `onScroll`, which says whether it used it; a
    /// used scroll goes no further, so the page does not scroll too. SwiftUI has no scroll wheel
    /// event, so this watches the window's own.
    struct ScrollWheelMonitor: NSViewRepresentable {
        /// The monitor sees events whatever SwiftUI has disabled, so it is told directly.
        let isEnabled: Bool
        /// Take events anywhere in the window rather than only over the view's bounds.
        var watchesWholeWindow = false
        let onScroll: @MainActor (ScrollWheel) -> Bool

        func makeNSView(context: Context) -> ScrollWheelMonitorView {
            let view = ScrollWheelMonitorView()
            view.isEnabled = isEnabled
            view.watchesWholeWindow = watchesWholeWindow
            view.onScroll = onScroll
            return view
        }

        func updateNSView(_ view: ScrollWheelMonitorView, context: Context) {
            view.isEnabled = isEnabled
            view.watchesWholeWindow = watchesWholeWindow
            view.onScroll = onScroll
        }

        static func dismantleNSView(_ view: ScrollWheelMonitorView, coordinator: ()) {
            view.stopWatching()
        }
    }
#endif
