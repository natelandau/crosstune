import SwiftUI

#if os(macOS)
    import AppKit
#else
    import GameController
#endif

/// Tells a press of Return from the repeats of a Return that the person still holds down since the
/// page before.
@MainActor
final class HeldReturnKey {
    #if os(macOS)
        /// Whether the press being handled now is a repeat. Read it before any `await`.
        var isRepeating: Bool {
            NSApp.currentEvent.map { $0.type == .keyDown && $0.isARepeat } ?? false
        }
    #else
        /// Whether the Return that was down as the page came is still down.
        private(set) var isRepeating = false

        /// Follows the key from the moment a page or a question shows, for `delay` and then until
        /// Return is up. A press has no event to ask here whether it is a repeat.
        func follow(for delay: Duration) async {
            let end = ContinuousClock.now + delay
            while true {
                isRepeating = Self.isDown
                if !isRepeating, ContinuousClock.now >= end { return }
                do {
                    try await Task.sleep(for: .milliseconds(20))
                } catch {
                    return
                }
            }
        }

        private static var isDown: Bool {
            let keys = GCKeyboard.coalesced?.keyboardInput
            return [GCKeyCode.returnOrEnter, .keypadEnter].contains { keys?.button(forKeyCode: $0)?.isPressed == true }
        }
    #endif
}
