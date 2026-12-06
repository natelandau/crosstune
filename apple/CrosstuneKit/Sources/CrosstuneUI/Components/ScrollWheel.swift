#if os(macOS)
    import SwiftUI

    /// One scroll wheel or trackpad scroll over a ``ScrollWheelMonitor``'s view.
    struct ScrollWheel {
        /// The scroll in points; a mouse wheel's lines are counted as 10 points each.
        let deltaX: Double
        let deltaY: Double
        let control: Bool
        /// The phase of a trackpad gesture; empty for a mouse wheel.
        let phase: NSEvent.Phase
        /// The phase of the momentum that follows a trackpad throw; empty otherwise.
        let momentumPhase: NSEvent.Phase
        /// Whether the deltas follow the fingers (natural scrolling) rather than the legacy direction.
        let isDirectionInvertedFromDevice: Bool
        /// The pointer's x from the view's leading edge.
        let x: Double
    }
#endif
