import SwiftUI

#if os(macOS)
    import AppKit
#endif

extension View {
    /// Gives the text field of a page the focus when the page opens, so the person can type at once.
    ///
    /// On the Mac a page can also come back by itself while the person works in another window. The
    /// field then waits until its own window is the key one, and leaves the focus where the person put
    /// it. The sheet has to open with `openingFocus: .firstField`, or its focus stop keeps the focus.
    func opensInField(_ isFocused: FocusState<Bool>.Binding) -> some View {
        #if os(macOS)
            background {
                OpeningFieldFocus { isFocused.wrappedValue = true }
            }
        #else
            onAppear { isFocused.wrappedValue = true }
        #endif
    }
}

#if os(macOS)
    private struct OpeningFieldFocus: NSViewRepresentable {
        let takeFocus: @MainActor () -> Void

        func makeNSView(context: Context) -> WindowWatch { WindowWatch(takeFocus: takeFocus) }

        func updateNSView(_ view: WindowWatch, context: Context) {}

        final class WindowWatch: NSView {
            private let takeFocus: @MainActor () -> Void
            private var isWaiting = true

            init(takeFocus: @escaping @MainActor () -> Void) {
                self.takeFocus = takeFocus
                super.init(frame: .zero)
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) {
                fatalError("init(coder:) is not supported")
            }

            override func viewWillMove(toWindow newWindow: NSWindow?) {
                super.viewWillMove(toWindow: newWindow)
                NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
                guard let newWindow else { return }
                NotificationCenter.default.addObserver(
                    self, selector: #selector(giveFocusSoon), name: NSWindow.didBecomeKeyNotification,
                    object: newWindow)
            }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                giveFocusSoon()
            }

            /// A turn later, so the page is in its window, and the window has settled the focus it
            /// restores when it becomes key.
            @objc private func giveFocusSoon() {
                Task { [weak self] in self?.giveFocus() }
            }

            private func giveFocus() {
                guard isWaiting, let window, window.isKeyWindow else { return }
                isWaiting = false
                // A window whose views have no focus holds it itself.
                if window.firstResponder === window { takeFocus() }
            }
        }
    }
#endif
