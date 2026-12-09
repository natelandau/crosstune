import CrosstuneDesign
import SwiftUI
import Testing

@testable import CrosstuneUI

struct ToolPanelTests {
    /// Focus returns to the tool Escape closed only once its popover is off screen and the window
    /// holds the keyboard again.
    @Test(
        arguments: [
            (true, false, true, true),
            (true, true, true, false),
            (true, false, false, false),
            (false, false, true, false),
        ])
    func focusReturnsOnceThePopoverHasGone(pending: Bool, popoverOnScreen: Bool, windowIsKey: Bool, returns: Bool) {
        #expect(
            ToolPopoverButton<EmptyView>.focusReturns(
                pending: pending, popoverOnScreen: popoverOnScreen, windowIsKey: windowIsKey) == returns)
    }
}
