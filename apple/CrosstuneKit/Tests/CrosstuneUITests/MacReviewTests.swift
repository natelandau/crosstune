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

            try await eventually { titleField("Sally An", in: page.host) != nil }
            let field = try #require(titleField("Sally An", in: page.host))
            try startTyping(in: field)

            try type("n", in: page.window)
            try await eventually { page.review.hasQuestions }
            try await waitForLayout(of: page.host)
            #expect(field.window === page.window)
            #expect(field.currentEditor() != nil)

            try type("ie", in: page.window)
            try await eventually { !page.review.hasQuestions }
            try await waitForLayout(of: page.host)
            #expect(field.currentEditor() != nil)
            #expect(page.review.rows.map(\.tune.title) == ["Sally Annie", "Forked Deer"])
        }

        /// The row that the person types in, and how far down the page is.
        struct TypingPlace: CustomTestStringConvertible {
            let testDescription: String
            let row: Int
            var offset: CGFloat = 0
            var title = "Sally An"

            static let all = [
                TypingPlace(testDescription: "page at its top", row: 0),
                // Nothing over the row is out of view, so there is nothing to scroll to.
                TypingPlace(testDescription: "row under its question", row: 0, title: "Sally Ann"),
                TypingPlace(testDescription: "row at the upper edge", row: 20, offset: 900),
                TypingPlace(testDescription: "row at the lower edge", row: 33, offset: 900),
            ]
        }

        /// In a narrow sheet the questions stand over the tunes, so each one that comes or goes
        /// changes how far down the row is in the content.
        @Test(arguments: TypingPlace.all)
        func aQuestionOverTheTunesLeavesTheRowWhereItIs(place: TypingPlace) async throws {
            let store = try root.open()
            defer { #expect(throws: Never.self) { try store.close() } }
            var titles = (1...40).map { "Tune \($0)" }
            titles[place.row] = place.title
            let page = try await openReview(of: titles, width: 900, in: store)
            defer { page.close() }
            try await waitForLayout(of: page.host)
            let scrollView = try #require(scrollViews(in: page.host).first)
            if place.offset > 0 {
                scroll(scrollView, to: CGPoint(x: 0, y: place.offset))
                try await waitForLayout(of: page.host)
            }

            let field = try #require(titleField(place.title, in: page.host))
            #expect(!field.visibleRect.isEmpty)
            try startTyping(in: field)
            let top = field.convert(field.bounds, to: nil).maxY
            func expectSamePlace() async throws {
                try await waitForLayout(of: page.host)
                #expect(field.window === page.window)
                #expect(field.currentEditor() != nil)
                #expect(abs(field.convert(field.bounds, to: nil).maxY - top) < 1)
            }

            if place.title == "Sally An" {
                try type("n", in: page.window)
                try await eventually { page.review.hasQuestions }
                try await expectSamePlace()
            }
            try type("ie", in: page.window)
            try await eventually { !page.review.hasQuestions }
            try await expectSamePlace()
            #expect(page.review.rows[place.row].tune.title == "Sally Annie")

            if place.title == "Sally Ann" {
                // The space that the question left goes with the person's next scroll.
                for name in [NSScrollView.willStartLiveScrollNotification, NSScrollView.didEndLiveScrollNotification] {
                    NotificationCenter.default.post(name: name, object: scrollView)
                    try await waitForLayout(of: page.host)
                }
                #expect(field.convert(field.bounds, to: nil).maxY > top + 1)
            }
        }

        /// An answer shows what it does under its question, which makes the questions higher.
        @Test func anAnswerLeavesTheQuestionsWhereTheyAre() async throws {
            let store = try root.open()
            defer { #expect(throws: Never.self) { try store.close() } }
            let page = try await openReview(of: ["Sally Ann"] + (1...40).map { "Tune \($0)" }, width: 900, in: store)
            defer { page.close() }
            try await waitForLayout(of: page.host)
            let field = try #require(titleField("Sally Ann", in: page.host))
            let top = field.convert(field.bounds, to: nil).maxY

            page.review.answer(.keepBoth, row: try #require(page.review.rows.first).key)
            try await waitForLayout(of: page.host)
            #expect(field.convert(field.bounds, to: nil).maxY < top - 1)
            #expect(scrollViews(in: page.host).first?.contentView.bounds.minY == 0)
        }

        /// The wheel of an older mouse moves a scroll view with no phase. Line 0 is the headings.
        @Test(arguments: [0, 2])
        func aSidewaysScrollWithNoPhaseMovesEveryLine(line: Int) async throws {
            let store = try root.open()
            defer { #expect(throws: Never.self) { try store.close() } }
            let page = try await openReview(of: (1...40).map { "Tune \($0)" }, width: 700, in: store)
            defer { page.close() }
            func lines() -> [NSScrollView] {
                scrollViews(in: page.host).dropFirst().filter { !$0.visibleRect.isEmpty }.sorted {
                    $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY
                }
            }
            /// The offsets of the lines that are on screen, with no doubles.
            func offsets() -> Set<CGFloat> { Set(lines().map { $0.contentView.bounds.minX.rounded() }) }
            try await eventually { offsets() == [0] }
            try await waitForLayout(of: page.host)

            let scrolled = lines()[line]
            for offset in [60, 25] as [CGFloat] {
                scroll(scrolled, to: CGPoint(x: offset, y: 0))
                try await eventually { offsets() == [offset] }
                try await waitForLayout(of: page.host)
                #expect(offsets() == [offset])
            }

            // A line that comes on screen starts at 0 and follows the others, which is no scroll.
            let pageScrollView = try #require(scrollViews(in: page.host).first)
            for offset in [1200, 0] as [CGFloat] {
                scroll(pageScrollView, to: CGPoint(x: 0, y: offset))
                try await waitForLayout(of: page.host)
                try await eventually { offsets() == [25] }
            }
            // A window where every column fits puts each line at its start, which is no scroll.
            page.window.setContentSize(CGSize(width: 1160, height: 600))
            try await eventually { offsets() == [0] }
            page.window.setContentSize(CGSize(width: 700, height: 600))
            try await eventually { offsets() == [25] }
        }

        // MARK: The page

        private struct Page {
            let review: ReviewSession
            let window: NSWindow
            let host: NSView

            @MainActor func close() {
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
            return Page(review: review, window: window, host: host)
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

        /// SwiftUI puts a change on screen after the current turn of the main actor.
        private func waitForLayout(of view: NSView) async throws {
            try await Task.sleep(for: .milliseconds(100))
            view.layoutSubtreeIfNeeded()
        }

        private func titleField(_ title: String, in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable, field.stringValue == title { return field }
            return view.subviews.lazy.compactMap { titleField(title, in: $0) }.first
        }

        /// Every scroll view, an outer one before the ones in it.
        private func scrollViews(in view: NSView) -> [NSScrollView] {
            let inside = view.subviews.flatMap(scrollViews)
            return if let scrollView = view as? NSScrollView { [scrollView] + inside } else { inside }
        }
    }
#endif
