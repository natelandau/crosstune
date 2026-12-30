#if os(macOS)
    import AppKit
    import SwiftUI

    /// Keeps the tunes of a review where they are on the screen, and the typing in them, when questions
    /// come, go, or change their height. Put it behind the tunes, in the page that scrolls.
    ///
    /// It moves the scroll view itself. The stacks of the page are lazy and only guess the heights of
    /// what is off the screen, so nothing knows how far a change moves a row before the layout.
    struct MacTunesInPlace: NSViewRepresentable {
        let review: ReviewSession

        func makeNSView(context: Context) -> TunesBackground { TunesBackground() }

        func updateNSView(_ view: TunesBackground, context: Context) {
            review.onWillChange = { [weak view] change in
                // The person who answers works in the questions, so an answer leaves the page where it is.
                if change != .answer { view?.keepTunesInPlace() }
            }
        }

        final class TunesBackground: NSView {
            /// A view of the tunes, and how far it is from the top of the page on the screen.
            private typealias Place = (view: NSView, top: CGFloat)

            /// The field that the person types in, and what is selected in it.
            private typealias Typing = (field: NSTextField, selection: NSRange)

            /// Whether places are noted that the run loop has not restored yet.
            private var isRestoring = false
            private var typingAtChange: Typing?

            /// The app's key window. A test gives its own, as the app is never in front there.
            var keyWindow: @MainActor () -> NSWindow? = { NSApplication.shared.keyWindow }

            /// Call it before the page shows a change.
            fileprivate func keepTunesInPlace() {
                // A layout can come between two changes, and the places after it are not the person's.
                guard !isRestoring else {
                    typingAtChange = typing() ?? typingAtChange
                    return
                }
                guard let scrollView = enclosingScrollView, let content = scrollView.documentView,
                    top(of: self, in: scrollView) < scrollView.contentView.bounds.height
                else { return }
                typingAtChange = typing()
                var places = Self.fields(in: content).map { Place($0, top(of: $0, in: scrollView)) }
                    .filter { $0.top > -$0.view.bounds.height && $0.top < scrollView.contentView.bounds.height }
                // The field that the person types in goes first.
                if let typed = places.firstIndex(where: { ($0.view as? NSTextField)?.currentEditor() != nil }) {
                    places.swapAt(0, typed)
                }
                // The stack can take every row off the page until the page scrolls back to them.
                places.append(Place(self, top(of: self, in: scrollView)))
                isRestoring = true
                // The run loop does this before it draws the change and before it takes the next key. An
                // open menu and a drag of the scroll bar have a mode of their own, which is a common one.
                RunLoop.main.perform(inModes: [.common]) { [weak self, places] in
                    MainActor.assumeIsolated { self?.restore(places) }
                }
            }

            private func restore(_ places: [Place]) {
                // Another window's sheet can lay out this page before the run loop gets here, and the
                // typing has then ended already.
                let typing = typing() ?? typingAtChange
                isRestoring = false
                typingAtChange = nil
                guard let window, let scrollView = enclosingScrollView else { return }
                // A scroll shows rows whose heights the stack only guessed, which can move the tunes again.
                for _ in 0..<5 {
                    window.contentView?.layoutSubtreeIfNeeded()
                    guard scroll(scrollView, toRestore: places) else { break }
                }
                // AppKit ends the typing in a row that the stack hides between the change and the scroll, and
                // leaves the focus to the window. Anything else that has the focus is the person's choice.
                guard let typing, !isTextInUseInAnotherWindow, typing.field.window === window,
                    window.firstResponder === window, window.makeFirstResponder(typing.field),
                    let editor = typing.field.currentEditor()
                else { return }
                // The title can have become shorter since.
                let length = (editor.string as NSString).length
                let start = min(typing.selection.location, length)
                editor.selectedRange = NSRange(
                    location: start, length: min(typing.selection.length, length - start))
            }

            /// Whether the person works in a text of another window. Text fields of different windows can
            /// share one field editor, so focus here could end the typing there. While another app is in
            /// front, no window is key.
            private var isTextInUseInAnotherWindow: Bool {
                guard let keyWindow = keyWindow(), keyWindow !== window else { return false }
                return keyWindow.firstResponder is NSTextView
            }

            private func typing() -> Typing? {
                guard let editor = window?.firstResponder as? NSTextView,
                    let field = editor.delegate as? NSTextField
                else { return nil }
                return (field, editor.selectedRange())
            }

            /// Scrolls as far as the content allows, and returns whether the page moved.
            private func scroll(_ scrollView: NSScrollView, toRestore places: [Place]) -> Bool {
                guard let content = scrollView.documentView,
                    let place = places.first(where: {
                        $0.view.isDescendant(of: content) && !$0.view.isHiddenOrHasHiddenAncestor
                    })
                else { return false }
                let page = scrollView.contentView.bounds
                let moved = page.offsetBy(dx: 0, dy: top(of: place.view, in: scrollView) - place.top)
                let offset = scrollView.contentView.constrainBoundsRect(moved).minY
                guard abs(offset - page.minY) >= 0.5 else { return false }
                scrollView.contentView.scroll(to: CGPoint(x: page.minX, y: offset))
                scrollView.reflectScrolledClipView(scrollView.contentView)
                return true
            }

            private func top(of view: NSView, in scrollView: NSScrollView) -> CGFloat {
                let page = scrollView.contentView
                return page.convert(view.bounds, from: view).minY - page.bounds.minY
            }

            private static func fields(in view: NSView) -> [NSTextField] {
                if let field = view as? NSTextField { return field.isEditable ? [field] : [] }
                return view.subviews.flatMap(fields)
            }
        }
    }
#endif
