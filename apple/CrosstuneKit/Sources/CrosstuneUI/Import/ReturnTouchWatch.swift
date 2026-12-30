#if os(iOS)
    import SwiftUI
    import UIKit

    extension View {
        /// Ends the hold of `returnKey` at each touch in the window, before a button acts on it, so
        /// a touch works while Return is down. SwiftUI has no gesture that sees the touches of a
        /// toolbar or of a question over the sheet.
        func endsHeldReturnOnTouch(_ returnKey: HeldReturnKey) -> some View {
            background { ReturnTouchWatch(returnKey: returnKey).accessibilityHidden(true) }
        }
    }

    private struct ReturnTouchWatch: UIViewRepresentable {
        let returnKey: HeldReturnKey

        func makeUIView(context: Context) -> WindowTouchView { WindowTouchView(returnKey: returnKey) }

        func updateUIView(_ view: WindowTouchView, context: Context) {}
    }

    /// Keeps the recognizer on whichever window holds this view.
    private final class WindowTouchView: UIView {
        private let recognizer: TouchStartRecognizer

        init(returnKey: HeldReturnKey) {
            recognizer = TouchStartRecognizer { returnKey.endHold() }
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.addGestureRecognizer(recognizer)
        }
    }

    /// Hears each touch as it starts, and takes none.
    private final class TouchStartRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
        private let onTouch: @MainActor () -> Void

        init(onTouch: @escaping @MainActor () -> Void) {
            self.onTouch = onTouch
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesEnded = false
            delegate = self
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            onTouch()
            return false
        }
    }
#endif
