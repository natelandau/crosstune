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
            // The columns fit only while no question stands beside them.
            let page = try await openReview(of: ["Sally An", "Forked Deer"], width: 1160, in: store)
            defer { page.close() }
            let field = try await titleField("Sally An", on: page)
            try startTyping(in: field)
            let columns = try #require(page.lines.first)
            let width = columns.frame.width

            try type("n", in: page.window)
            try await eventually { columns.frame.width < width - 1 }
            #expect(field.window === page.window)
            #expect(field.currentEditor() != nil)

            try type("ie", in: page.window)
            try await eventually { abs(columns.frame.width - width) < 1 }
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
                TypingPlace(testDescription: "40 tunes, page at its top", tuneCount: 40, row: 0),
                TypingPlace(testDescription: "40 tunes, row at the upper edge", tuneCount: 40, row: 20, distance: 30),
                TypingPlace(testDescription: "40 tunes, row at the lower edge", tuneCount: 40, row: 25, distance: 560),
                TypingPlace(testDescription: "40 tunes, page at its end", tuneCount: 40, row: 39, distance: 0),
            ]
        }

        /// In a narrow sheet the questions stand over the tunes, so each one that comes or goes moves
        /// the row in the content.
        @Test(arguments: TypingPlace.all)
        func aQuestionOverTheTunesLeavesTheRowInViewAndInUse(place: TypingPlace) async throws {
            let store = try root.open()
            defer { #expect(throws: Never.self) { try store.close() } }
            var titles = (1...place.tuneCount).map { "Tune \($0)" }
            titles[place.row] = "Sally An"
            let page = try await openReview(of: titles, width: 900, in: store)
            defer { page.close() }
            let (scrollView, content) = (page.scrollView, try #require(page.scrollView.documentView))
            try await eventually {
                let field = titleField("Sally An", in: page.host)
                // A row far down is not made yet. About the height of a row for each one over it.
                let top = field.map { $0.convert($0.bounds, to: content).minY } ?? CGFloat(place.row * 37 + 200)
                let end = content.frame.height - scrollView.contentView.bounds.height
                let offset = max(min(top - place.distance, end), 0)
                let isThere = abs(scrollView.contentView.bounds.minY - offset) < 1
                if !isThere { scroll(scrollView, to: CGPoint(x: 0, y: offset)) }
                return isThere && field.map(isInView) == true
            }

            let field = try #require(titleField("Sally An", in: page.host))
            try startTyping(in: field)
            let topInWindow = field.convert(field.bounds, to: nil).maxY
            func topInContent() -> CGFloat { field.convert(field.bounds, to: content).minY }
            let topWithNoQuestion = topInContent()

            func expectInUse(isAsked: Bool, title: String) async throws {
                #expect(page.review.hasQuestions == isAsked)
                // With no question the tunes start at the top. Lower rows of a long list cannot say so,
                // since a lazy stack guesses the heights over them.
                if place.row < 4 {
                    try await eventually {
                        let distance = topInContent() - topWithNoQuestion
                        return isAsked ? distance > 100 : abs(distance) < 1
                    }
                }
                try await eventually { field.currentEditor() != nil && field.window === page.window }
                try await eventually { isInView(field) }
                if place.tuneCount == 40 {
                    try await eventually { abs(field.convert(field.bounds, to: nil).maxY - topInWindow) < 1 }
                }
                let visible = scrollView.contentView.bounds
                #expect(visible.minY >= 0 && visible.maxY <= max(content.frame.height, visible.height))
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

        /// An answer shows what it does under its question, which makes the questions higher.
        @Test func anAnswerLeavesItsQuestionWhereItIs() async throws {
            let store = try root.open()
            defer { #expect(throws: Never.self) { try store.close() } }
            let page = try await openReview(
                of: ["Sally Ann", "Forked Deer", "Forked Deer", "Lost Girl"], width: 900, in: store)
            defer { page.close() }
            let content = try #require(page.scrollView.documentView)
            let field = try await titleField("Sally Ann", on: page)
            func top() -> CGFloat { field.convert(field.bounds, to: content).minY }
            #expect(page.review.questions.count == 2)
            let topUnderTwo = top()
            page.review.setTitle("Sally Annie", row: page.review.rows[0].key)
            try await eventually { top() < topUnderTwo - 1 }

            let (topUnderOne, offset) = (top(), page.scrollView.contentView.bounds.minY)
            page.review.answer(.keepBoth, row: page.review.rows[2].key)
            try await eventually { top() > topUnderOne + 1 }
            #expect(page.scrollView.contentView.bounds.minY == offset)
        }

        /// The wheel of an older mouse moves a scroll view with no phase. Line 0 is the headings.
        @Test(arguments: [0, 2])
        func aSidewaysScrollWithNoPhaseMovesEveryLine(line: Int) async throws {
            let store = try root.open()
            defer { #expect(throws: Never.self) { try store.close() } }
            let page = try await openReview(of: (1...40).map { "Tune \($0)" }, width: 700, in: store)
            defer { page.close() }
            /// The offsets of the lines that are on screen, with no doubles.
            func offsets() -> Set<CGFloat> { Set(page.lines.map { $0.contentView.bounds.minX.rounded() }) }
            _ = try await titleField("Tune 1", on: page)

            let scrolled = page.lines[line]
            for offset in [60, 25] as [CGFloat] {
                scroll(scrolled, to: CGPoint(x: offset, y: 0))
                try await eventually { offsets() == [offset] }
            }

            // A line that comes on screen starts at 0 and follows the others, which is no scroll.
            for (offset, title) in [(1200, "Tune 35"), (0, "Tune 1")] as [(CGFloat, String)] {
                scroll(page.scrollView, to: CGPoint(x: 0, y: offset))
                try await eventually { titleField(title, in: page.host)?.visibleRect.isEmpty == false }
                try await eventually { offsets() == [25] }
            }
            // A window where every column fits puts each line at its start, which is no scroll.
            page.window.setContentSize(CGSize(width: 1160, height: 600))
            try await eventually { offsets() == [0] }
            page.window.setContentSize(CGSize(width: 700, height: 600))
            try await eventually { offsets() == [25] }
        }

        // MARK: The page

        @MainActor private struct Page {
            let review: ReviewSession
            let window: NSWindow
            let host: NSView
            /// The scroll view of the whole page.
            let scrollView: NSScrollView

            /// The sideways scroll views on the screen, from the top: the headings, then the rows.
            var lines: [NSScrollView] {
                scrollViews(in: scrollView).dropFirst().filter { !$0.visibleRect.isEmpty }.sorted {
                    $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY
                }
            }

            func close() {
                window.contentView = nil
                window.close()
            }
        }

        /// Opens the review of a table with a tune for each title, beside a catalog with "Sally Ann".
        private func openReview(of titles: [String], width: CGFloat, in store: CrosstuneStore) async throws -> Page {
            _ = try await Commands(store: store).createTune(
                TuneInput(title: "Sally Ann"), userTune: UserTuneInput(status: "known"), at: noon)
            let model = ImportModel(
                store: store, analytics: .noop, entry: .settings, isOffline: { false }, hasImportService: { true })
            await model.setShowsColumnsOnReview(true)
            model.choose(.paste)
            let rows = titles.map { "\($0)\tA\tKnown\tOld-Time\tReel\tA note" }
            model.text = (["Title\tKey\tStatus\tGenre\tType\tNotes"] + rows).joined(separator: "\n")
            await model.continueToNextPage()
            let review = try #require(model.review)

            let window = hiddenWindow(
                size: CGSize(width: width, height: 600), styleMask: [.titled], appearance: .aqua, reportsKey: true)
            let host = NSHostingView(rootView: MacReview(review: review, model: model).environment(\.store, store))
            // The window keeps its size, whatever the page would like.
            host.sizingOptions = []
            window.contentView = host
            window.orderFrontRegardless()
            try await eventually { !scrollViews(in: host).isEmpty }
            // The bars of a trackpad take no width, so the page keeps its width when it starts to scroll.
            scrollViews(in: host)[0].scrollerStyle = .overlay
            return Page(review: review, window: window, host: host, scrollView: scrollViews(in: host)[0])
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

        /// Moves a scroll view as a wheel with no phases does.
        private func scroll(_ scrollView: NSScrollView, to offset: CGPoint) {
            scrollView.contentView.scroll(to: offset)
            scrollView.reflectScrolledClipView(scrollView.contentView)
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
