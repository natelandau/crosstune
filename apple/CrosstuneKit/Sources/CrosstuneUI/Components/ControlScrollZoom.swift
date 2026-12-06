#if os(macOS)
    import SwiftUI

    /// Zooms by Control and the scroll wheel over the view it backs, as maps and editors do on
    /// a Mac.
    struct ControlScrollZoom: View {
        let isEnabled: Bool
        /// Takes how many times to zoom in (under 1 zooms out) and the pointer's x from the
        /// view's leading edge.
        let onZoom: @MainActor (Double, Double) -> Void

        /// How far one point of scrolling zooms; a trackpad reports many small points.
        private static let rate = 0.01

        var body: some View {
            ScrollWheelMonitor(isEnabled: isEnabled) { wheel in
                guard wheel.control else { return false }
                onZoom(exp(wheel.deltaY * Self.rate), wheel.x)
                return true
            }
        }
    }
#endif
