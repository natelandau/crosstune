#if os(iOS)
    import SwiftUI
    import UIKit

    /// Reports a swipe down, or a tap outside, on a sheet that `interactiveDismissDisabled` keeps
    /// open, which SwiftUI itself does not report. Put it inside the sheet.
    struct RefusedDismissalWatch: UIViewControllerRepresentable {
        let onRefusal: @MainActor () -> Void

        func makeUIViewController(context: Context) -> Controller {
            Controller(onRefusal: onRefusal)
        }

        func updateUIViewController(_ controller: Controller, context: Context) {
            controller.watcher.onRefusal = onRefusal
            controller.watch()
        }

        final class Controller: UIViewController {
            let watcher: Watcher

            init(onRefusal: @escaping @MainActor () -> Void) {
                watcher = Watcher(onRefusal: onRefusal)
                super.init(nibName: nil, bundle: nil)
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) {
                fatalError("init(coder:) is not supported")
            }

            override func viewWillAppear(_ animated: Bool) {
                super.viewWillAppear(animated)
                watch()
            }

            /// The sheet that holds this view. A controller that is not presented itself would make a
            /// presentation controller of its own when asked for one.
            private var sheet: UIPresentationController? {
                var top: UIViewController = self
                while let parent = top.parent { top = parent }
                return top.presentingViewController == nil ? nil : top.presentationController
            }

            /// SwiftUI hears of a dismissal through its own delegate, so it gets its place back.
            override func viewDidDisappear(_ animated: Bool) {
                super.viewDidDisappear(animated)
                guard let sheet, sheet.delegate === watcher else { return }
                sheet.delegate = watcher.original
            }

            func watch() {
                guard let sheet, sheet.delegate !== watcher else { return }
                watcher.original = sheet.delegate
                sheet.delegate = watcher
            }
        }

        /// Stands before SwiftUI's own delegate, and passes on every call that it does not take.
        final class Watcher: NSObject, UIAdaptivePresentationControllerDelegate {
            var onRefusal: @MainActor () -> Void
            /// UIKit asks what this object responds to on the main thread only, through methods that
            /// carry no actor.
            nonisolated(unsafe) weak var original: (any UIAdaptivePresentationControllerDelegate)?

            init(onRefusal: @escaping @MainActor () -> Void) {
                self.onRefusal = onRefusal
            }

            func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
                original?.presentationControllerDidAttemptToDismiss?(presentationController)
                onRefusal()
            }

            override func responds(to selector: Selector!) -> Bool {
                super.responds(to: selector) || original?.responds(to: selector) == true
            }

            override func forwardingTarget(for selector: Selector!) -> Any? {
                original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
            }
        }
    }
#endif
