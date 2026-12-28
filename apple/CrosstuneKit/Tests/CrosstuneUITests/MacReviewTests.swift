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
            _ = try await Commands(store: store).createTune(
                TuneInput(title: "Sally Ann"), userTune: UserTuneInput(status: "known"), at: noon)
            let model = ImportModel(
                store: store, analytics: .noop, entry: .settings, isOffline: { false }, hasImportService: { true })
            await model.setShowsColumnsOnReview(true)
            model.choose(.paste)
            // The columns fit only while no question stands beside them.
            model.text = """
                Title\tKey\tStatus\tGenre\tType\tNotes
                Sally An\tA\tKnown\tOld-Time\tReel\tA note
                Forked Deer\tD\tKnown\tOld-Time\tReel\tA note
                """
            await model.continueToNextPage()
            let review = try #require(model.review)

            let window = hiddenWindow(
                size: CGSize(width: 1160, height: 600), styleMask: [.titled], appearance: .aqua, reportsKey: true)
            defer {
                window.contentView = nil
                window.close()
            }
            let host = NSHostingView(rootView: MacReview(review: review, model: model).environment(\.store, store))
            window.contentView = host
            window.orderFrontRegardless()

            try await eventually { titleField("Sally An", in: host) != nil }
            let field = try #require(titleField("Sally An", in: host))
            #expect(window.makeFirstResponder(field))
            func type(_ text: String) throws {
                let editor = try #require(window.firstResponder as? NSTextView)
                editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            try #require(window.firstResponder as? NSTextView).moveToEndOfDocument(nil)

            try type("n")
            try await eventually { review.hasQuestions }
            try await waitForLayout(of: host)
            #expect(field.window === window)
            #expect(field.currentEditor() != nil)

            try type("ie")
            try await eventually { !review.hasQuestions }
            try await waitForLayout(of: host)
            #expect(field.currentEditor() != nil)
            #expect(review.rows.map(\.tune.title) == ["Sally Annie", "Forked Deer"])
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
    }
#endif
