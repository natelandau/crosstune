import SwiftUI

#if os(macOS)
    import AppKit
#else
    import GameController
#endif

/// Tells a press that the person means for the main button from a Return that was meant for
/// something else: one held down since the page before, or one typed in a text field.
@MainActor
final class HeldReturnKey {
    /// Whether the Return that was down as the page came still counts as down.
    private(set) var isHeld = false

    private let isReturnDown: @MainActor () -> Bool
    /// Changes when a hold ends early, so the loop that follows it stops.
    private var endedHolds = 0

    init(isReturnDown: @escaping @MainActor () -> Bool = { HeldReturnKey.isKeyboardReturnDown }) {
        self.isReturnDown = isReturnDown
    }

    /// Follows the key from the moment a page or a question shows, for `delay` and then until
    /// Return is up or ``endHold()`` runs.
    func follow(for delay: Duration) async {
        let endedHolds = endedHolds
        let end = ContinuousClock.now + delay
        while endedHolds == self.endedHolds {
            isHeld = isReturnDown()
            if !isHeld, ContinuousClock.now >= end { return }
            do {
                try await Task.sleep(for: .milliseconds(20))
            } catch {
                return
            }
        }
    }

    /// Ends the hold with the key still down. Call it for a touch, which is always meant, and when
    /// the app becomes inactive, since the key up then goes to another app.
    func endHold() {
        endedHolds += 1
        isHeld = false
    }

    #if os(macOS)
        /// Whether the press being handled now was not meant for the main button. Read it before any
        /// `await`.
        var isStrayPress: Bool {
            guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
            if event.isARepeat { return true }
            let focused = event.window?.firstResponder as? NSTextView
            return focused?.isEditable == true
        }

        /// The Mac asks the key event itself.
        private static var isKeyboardReturnDown: Bool { false }
    #else
        /// Whether the press being handled now was not meant for the main button. A press has no
        /// event to ask here whether it is a repeat.
        var isStrayPress: Bool { isHeld }

        private static var isKeyboardReturnDown: Bool {
            let keys = GCKeyboard.coalesced?.keyboardInput
            return [GCKeyCode.returnOrEnter, .keypadEnter].contains { keys?.button(forKeyCode: $0)?.isPressed == true }
        }
    #endif
}
