#if os(macOS)
    import AppKit
    import CrosstuneAnalytics
    import CrosstuneCommands
    import CrosstuneStore
    import CrosstuneTestSupport
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    /// The review as the person uses it, in a window that they do not see.
    @MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
    struct MacReviewTests {
        private let root = TemporaryRoot()

        /// A title that starts to match a tune of the catalog gets a question beside the tunes, and
        /// loses it with the next key.
        @Test func aQuestionThatComesAndGoesLeavesTheFocusInTheTitle() async throws {
            let store = try root.open()
            defer { #expect(throws: Never.self) { try store.close() } }
            let page = try await openReview(of: ["Sally An", "Forked Deer"], width: 1160, in: store)
            defer { page.close() }
            let field = try await titleField("Sally An", on: page)
            try startTyping(in: field)

            try type("n", in: page.window)
            try await eventually { page.shows(questions: 1) }
            try await waitForLayout(of: page)
            #expect(field.window === page.window)
            #expect(field.currentEditor() != nil)

            try type("ie", in: page.window)
            try await eventually { page.shows(questions: 0) }
            try await waitForLayout(of: page)
            #expect(field.currentEditor() != nil)
            #expect(page.review.rows.map(\.tune.title) == ["Sally Annie", "Forked Deer"])
        }

        /// The row that the person types in.
        struct TypingPlace: CustomTestStringConvertible {
            let testDescription: String
            let tuneCount: Int
            let row: Int
            /// How far the row is from the top of the window, where the page can scroll so far.
            var distance: CGFloat = 1000

            static let all = [
                TypingPlace(testDescription: "4 tunes, first row", tuneCount: 4, row: 0),
                TypingPlace(testDescription: "4 tunes, second row", tuneCount: 4, row: 1),
                TypingPlace(testDescription: "4 tunes, last row", tuneCount: 4, row: 3),
                TypingPlace(testDescription: "9 tunes, last row", tuneCount: 9, row: 8),
                TypingPlace(testDescription: "40 tunes, page at its top", tuneCount: 40, row: 0),
                TypingPlace(testDescription: "40 tunes, row at the upper edge", tuneCount: 40, row: 20, distance: 30),
                TypingPlace(testDescription: "40 tunes, row at the lower edge", tuneCount: 40, row: 25, distance: 560),
                TypingPlace(testDescription: "40 tunes, page at its end", tuneCount: 40, row: 39, distance: 0),
            ]
        }

        /// In a narrow sheet the questions stand over the tunes, so each one that comes or goes moves
        /// the row in the content. Scroll bars that take width also narrow a short list that a question
        /// makes too tall.
        @Test(arguments: TypingPlace.all, [NSScroller.Style.overlay, .legacy])
        func aQuestionOverTheTunesLeavesTheRowInViewAndInUse(
            place: TypingPlace, scrollBars: NSScroller.Style
        ) async throws {
            let store = try root.open()
            defer { #expect(throws: Never.self) { try store.close() } }
            var titles = (1...place.tuneCount).map { "Tune \($0)" }
            titles[place.row] = "Sally An"
            let page = try await openReview(of: titles, width: 900, scrollBars: scrollBars, in: store)
            defer { page.close() }
            let field = try await scrollToField("Sally An", distance: place.distance, on: page)
            try startTyping(in: field)

            func expectInUse(isAsked: Bool, title: String) async throws {
                try await eventually { page.shows(questions: isAsked ? 1 : 0) }
                try await waitForLayout(of: page)
                #expect(field.currentEditor() != nil && field.window === page.window)
                #expect(isInView(field))
                #expect(field.stringValue == title)
                #expect(page.review.rows[place.row].tune.title == title)
            }

            try type("n", in: page.window)
            try await expectInUse(isAsked: true, title: "Sally Ann")
            try type("ie", in: page.window)
            try await expectInUse(isAsked: false, title: "Sally Annie")
            for _ in 0..<2 { try #require(page.window.firstResponder as? NSTextView).deleteBackward(nil) }
            try await expectInUse(isAsked: true, title: "Sally Ann")
        }

        /// Another window that opens a sheet lays out this one too, before the row is back in its place.
        @Test(arguments: TypingPlace.all.filter { $0.row > 3 })
        func aLayoutRightAfterAChangeLeavesTheTitleInUse(place: TypingPlace) async throws {
            let store = try root.open()
            defer { #expect(throws: Never.self) { try store.close() } }
            var titles = (1...place.tuneCount).map { "Tune \($0)" }
            titles[place.row] = "Sally An"
            let page = try await openReview(of: titles, width: 900, in: store)
            defer { page.close() }
            let field = try await scrollToField("Sally An", distance: place.distance, on: page)
            try startTyping(in: field)

            // The cursor goes on from where the key left it.
            try type("n", in: page.window)
            try endTypingAsALayoutDoes(in: field, on: page)
            try await waitForLayout(of: page)
            #expect(field.currentEditor()?.selectedRange == NSRange(location: 9, length: 0))

            // Another device adds a tune while a part of the title is selected.
            let selection = NSRange(location: 2, length: 3)
            field.currentEditor()?.selectedRange = selection
            // Enough questions to push the row off the page.
            for title in titles.prefix(8) {
                _ = try await Commands(store: store).createTune(
                    TuneInput(title: title), userTune: UserTuneInput(status: "known"), at: noon)
            }
            let opening = try await ReviewSession.Opening.read(from: store)
            page.review.refresh(opening)
            try endTypingAsALayoutDoes(in: field, on: page)
            try await waitForLayout(of: page)
            #expect(field.currentEditor()?.selectedRange == selection)
        }

        /// What has the focus when a row whose typing ended is back in its place.
        enum Focus: CaseIterable {
            case thisWindow, anotherField, fieldInAnotherWindow, anotherWindow, anotherApp

            var isElsewhere: Bool { self == .anotherField || self == .fieldInAnotherWindow }
        }

        @Test(arguments: Focus.allCases)
        func aRowBackInItsPlaceTakesNoFocusFromAFieldInUse(focus: Focus) async throws {
            let store = try root.open()
            defer { #expect(throws: Never.self) { try store.close() } }
            var titles = (1...40).map { "Tune \($0)" }
            titles[20] = "Sally An"
            let page = try await openReview(of: titles, width: 900, in: store)
            defer { page.close() }
            let other = hiddenWindow(
                size: CGSize(width: 200, height: 100), styleMask: [.titled], appearance: .aqua)
            defer { other.close() }
            let otherField = NSTextField(string: "Lost Girl")
            other.contentView = otherField
            let tunes = try #require(tunesBackground(in: page.host))
            tunes.keyWindow = {
                switch focus {
                case .thisWindow, .anotherField: page.window
                case .fieldInAnotherWindow, .anotherWindow: other
                case .anotherApp: nil
                }
            }
            let field = try await scrollToField("Sally An", distance: 30, on: page)
            let below = try await titleField("Tune 26", on: page)
            try startTyping(in: field)

            try type("n", in: page.window)
            try endTypingAsALayoutDoes(in: field, on: page)
            switch focus {
            case .anotherField: #expect(page.window.makeFirstResponder(below))
            case .fieldInAnotherWindow: #expect(other.makeFirstResponder(otherField))
            case .thisWindow, .anotherWindow, .anotherApp: break
            }
            trackEvents()
            #expect((field.currentEditor() == nil) == focus.isElsewhere)
            #expect((below.currentEditor() != nil) == (focus == .anotherField))
            #expect((otherField.currentEditor() != nil) == (focus == .fieldInAnotherWindow))
        }

        // MARK: The page

        @MainActor private struct Page {
            let review: ReviewSession
            let window: NSWindow
            let host: NSView
            /// The scroll view of the whole page.
            let scrollView: NSScrollView
            let stopAccessibility: () -> Void

            /// Whether the page has this many questions about names, on the screen or scrolled out of it.
            func shows(questions count: Int) -> Bool {
                let title = count == 0 ? ImportCopy.sameNameQuestion : ImportCopy.sameNameHeader(count)
                return (accessibilityElement(in: host) { $0.contains(title) } != nil) == (count > 0)
            }

            func close() {
                stopAccessibility()
                window.contentView = nil
                window.close()
            }
        }

        /// Opens the review of a table with a tune for each title, beside a catalog with "Sally Ann".
        private func openReview(
            of titles: [String], width: CGFloat, scrollBars: NSScroller.Style = .overlay, in store: CrosstuneStore
        ) async throws -> Page {
            _ = try await Commands(store: store).createTune(
                TuneInput(title: "Sally Ann"), userTune: UserTuneInput(status: "known"), at: noon)
            let model = ImportModel(
                store: store, analytics: .noop, entry: .settings, isOffline: { false }, importService: { nil })
            await model.setShowsColumnsOnReview(true)
            model.choose(.paste)
            let rows = titles.map { "\($0)\tA\tKnown\tOld-Time\tReel\tA note" }
            model.text = (["Title\tKey\tStatus\tGenre\tType\tNotes"] + rows).joined(separator: "\n")
            await model.pressContinue()
            let review = try #require(model.review)

            let window = hiddenWindow(
                size: CGSize(width: width, height: 600), styleMask: [.titled], appearance: .aqua, reportsKey: true)
            let host = NSHostingView(rootView: MacReview(review: review, model: model).environment(\.store, store))
            // The window keeps its size, whatever the page would like.
            host.sizingOptions = []
            window.contentView = host
            window.orderFrontRegardless()
            try await eventually { !scrollViews(in: host).isEmpty }
            scrollViews(in: host)[0].scrollerStyle = scrollBars
            return Page(
                review: review, window: window, host: host, scrollView: scrollViews(in: host)[0],
                stopAccessibility: buildAccessibilityElements())
        }

        /// Scrolls the page until the field of a row is `distance` under its top, as far as the content
        /// allows.
        private func scrollToField(
            _ title: String, distance: CGFloat, on page: Page
        ) async throws -> NSTextField {
            let (scrollView, content) = (page.scrollView, try #require(page.scrollView.documentView))
            try await eventually {
                page.host.layoutSubtreeIfNeeded()
                let visible = scrollView.contentView.bounds
                let field = titleField(title, in: page.host)
                // A row far down has no field yet, so look for it from the top.
                let top = field.map { $0.convert($0.bounds, to: content).minY - distance } ?? visible.maxY
                let offset = max(min(top, content.frame.height - visible.height), 0)
                let isThere = abs(visible.minY - offset) < 1
                if !isThere { scroll(scrollView, to: CGPoint(x: 0, y: offset)) }
                return isThere && field.map(isInView) == true
            }
            return try #require(titleField(title, in: page.host))
        }

        private func startTyping(in field: NSTextField) throws {
            let window = try #require(field.window)
            #expect(window.makeFirstResponder(field))
            try #require(window.firstResponder as? NSTextView).moveToEndOfDocument(nil)
        }

        private func type(_ text: String, in window: NSWindow) throws {
            let editor = try #require(window.firstResponder as? NSTextView)
            editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        }

        /// Lays out the page, and ends the typing as AppKit does when the layout hides the row. Whether
        /// SwiftUI hides a row near the edge of the page depends on the version of macOS.
        private func endTypingAsALayoutDoes(in field: NSTextField, on page: Page) throws {
            page.host.layoutSubtreeIfNeeded()
            page.window.makeFirstResponder(nil)
            try #require(field.currentEditor() == nil)
        }

        /// Runs the main loop as an open menu does.
        private func trackEvents() {
            CFRunLoopRunInMode(CFRunLoopMode(RunLoop.Mode.eventTracking.rawValue as CFString), 0.1, false)
        }

        /// Moves a scroll view as a wheel with no phases does.
        private func scroll(_ scrollView: NSScrollView, to offset: CGPoint) {
            scrollView.contentView.scroll(to: offset)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        /// Waits until the size and the scroll of the page stay the same from one turn to the next.
        private func waitForLayout(of page: Page) async throws {
            var last: [CGRect] = []
            var sameTurns = 0
            try await eventually {
                page.host.layoutSubtreeIfNeeded()
                let now = [page.scrollView.documentView?.frame ?? .zero, page.scrollView.contentView.bounds]
                sameTurns = now == last ? sameTurns + 1 : 0
                last = now
                return sameTurns == 5
            }
        }

        /// Whether the whole height of a field is on the screen.
        private func isInView(_ field: NSTextField) -> Bool {
            !field.isHiddenOrHasHiddenAncestor && field.visibleRect.height >= field.bounds.height
        }

        /// Waits for the field of a title, in a page whose layout no longer changes.
        private func titleField(_ title: String, on page: Page) async throws -> NSTextField {
            var last: CGRect?
            try await eventually {
                page.host.layoutSubtreeIfNeeded()
                let place = titleField(title, in: page.host).map { $0.convert($0.bounds, to: nil) }
                defer { last = place }
                return place != nil && place == last
            }
            return try #require(titleField(title, in: page.host))
        }

        private func tunesBackground(in view: NSView) -> MacTunesInPlace.TunesBackground? {
            (view as? MacTunesInPlace.TunesBackground) ?? view.subviews.lazy.compactMap(tunesBackground).first
        }

        private func titleField(_ title: String, in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable, field.stringValue == title { return field }
            return view.subviews.lazy.compactMap { titleField(title, in: $0) }.first
        }
    }

    /// Every scroll view, an outer one before the ones in it.
    @MainActor private func scrollViews(in view: NSView) -> [NSScrollView] {
        let inside = view.subviews.flatMap(scrollViews)
        return if let scrollView = view as? NSScrollView { [scrollView] + inside } else { inside }
    }
#endif
