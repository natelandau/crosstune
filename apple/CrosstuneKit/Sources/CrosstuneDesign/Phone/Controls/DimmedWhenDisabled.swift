import SwiftUI

extension View {
    /// Disables the view and dims it, so a blocked control reads as unavailable.
    package func dimmedWhenDisabled(_ isDisabled: Bool) -> some View {
        disabled(isDisabled).opacity(isDisabled ? ControlMetrics.disabledSurfaceOpacity : 1)
    }
}
