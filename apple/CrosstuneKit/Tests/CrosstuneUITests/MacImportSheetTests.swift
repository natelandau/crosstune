#if os(macOS)
    import AppKit
    import CrosstuneAnalytics
    import CrosstuneDesign
    import CrosstuneTestSupport
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    /// The window that the Mac gives the import.
    @MainActor @Suite(.serialized) struct MacImportSheetTests {
        private let root = TemporaryRoot()

        private struct SheetOpener: View {
            let size: MacSheetSize
            @State private var isPresented = true

            var body: some View {
                Color.clear.sheet(isPresented: $isPresented) {
                    MacSheet(title: "Title", size: size, cancel: .cancel("Cancel") {}, primary: nil) { Color.clear }
                }
            }
        }

        /// Opens the import sheet over a window of `size`, and gives its size and whether the person can
        /// resize it.
        private func openedSheet(over size: CGSize) async throws -> (size: CGSize, isResizable: Bool) {
            let window = hiddenWindow(size: size, styleMask: [.titled, .resizable], appearance: .aqua)
            defer {
                window.contentView = nil
                window.close()
            }
            window.contentView = NSHostingView(
                rootView: SheetOpener(size: .importing(from: .emptyCatalog, over: window))
                    .frame(width: size.width, height: size.height))
            window.orderBack(nil)
            try await eventually { window.attachedSheet != nil }
            let sheet = try #require(window.attachedSheet)
            return (sheet.frame.size, sheet.styleMask.contains(.resizable))
        }

        @Test(arguments: [CGSize(width: 1400, height: 1000), CGSize(width: 760, height: 560)])
        func thePersonCanResizeASheetThatFitsItsWindow(size: CGSize) async throws {
            let sheet = try await openedSheet(over: size)
            #expect(sheet.isResizable)
            #expect(sheet.size.width <= size.width)
            #expect(sheet.size.height <= size.height)
        }

        private final class FocusableView: NSView {
            override var acceptsFirstResponder: Bool { true }
        }

        @MainActor private struct OpenImport {
            let model: ImportModel
            let window: NSWindow

            /// Whether a text field of the page has the focus.
            var isTyping: Bool { window.firstResponder is NSTextView }

            /// Whether the window itself has the focus, or the sheet's focus stop, which is one point
            /// in size. Every control is larger.
            var hasNothingToPressInFocus: Bool {
                if window.firstResponder === window { return true }
                guard let view = window.firstResponder as? NSView else { return false }
                return view.frame.width <= 1 && view.frame.height <= 1
            }
        }

        /// Opens the pages of the import in a window that says it is the key one.
        private func openedImport(_ service: FakeImportService) throws -> OpenImport {
            let store = try root.open()
            let opened = OpenImport(
                model: ImportModel(
                    store: store, analytics: .noop, entry: .settings, isOffline: { false },
                    importService: { service }),
                window: hiddenWindow(
                    size: CGSize(width: 1160, height: 680), styleMask: [.titled], appearance: .aqua,
                    reportsKey: true))
            let host = NSHostingView(
                rootView: ImportContent(model: opened.model, size: .importing(from: .settings, over: nil))
                    .environment(\.store, store))
            host.sizingOptions = []
            opened.window.contentView = host
            opened.window.orderFrontRegardless()
            return opened
        }

        /// Gives the views of a page the turns they need to take the focus.
        private func waitForFocus(in window: NSWindow) async throws {
            for _ in 0..<20 {
                window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(10))
            }
        }

        private func pressEscape(in window: NSWindow) throws {
            let key = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
            #expect(window.performKeyEquivalent(with: key))
        }

        @Test(arguments: [ImportSource.paste, .playlistLink])
        func aPageWithATextFieldOpensInIt(source: ImportSource) async throws {
            let opened = try openedImport(FakeImportService())
            defer { opened.window.close() }
            for _ in 0..<2 {
                try await waitForFocus(in: opened.window)
                #expect(opened.hasNothingToPressInFocus)
                opened.model.choose(source)
                try await eventually { opened.isTyping }
                try pressEscape(in: opened.window)
                try await eventually { opened.model.page == .source }
            }
            opened.model.choose(.file)
            try await waitForFocus(in: opened.window)
            #expect(opened.hasNothingToPressInFocus)
        }

        /// The person goes to another window while the playlist is read, and then comes back.
        @Test(arguments: [false, true])
        func aPageThatComesBackWaitsForItsWindow(anotherViewHasTheFocus: Bool) async throws {
            let service = FakeImportService()
            service.answerPlaylist([.failure(.privatePlaylist)])
            let opened = try openedImport(service)
            defer { opened.window.close() }
            let (model, window) = (opened.model, opened.window)
            model.choose(.playlistLink)
            try await eventually { opened.isTyping }
            model.playlist = "https://music.apple.com/us/playlist/jam/pl.abc123"
            await model.pressContinue()
            reportKey(false, of: window)

            try await eventually { model.failure == ImportCopy.privatePlaylist }
            try await waitForFocus(in: window)
            #expect(model.page == .link)
            #expect(opened.isTyping == false)

            if anotherViewHasTheFocus {
                let other = FocusableView()
                window.contentView?.addSubview(other)
                #expect(window.makeFirstResponder(other))
            }
            reportKey(true, of: window)
            try await waitForFocus(in: window)
            #expect(opened.isTyping == !anotherViewHasTheFocus)
        }

        /// The Settings window is too small, and no window is the key one while another app is in front.
        @Test(arguments: [ImportEntry.settings, .emptyCatalog])
        func aSheetWithNoLargeWindowHasRoomForTheColumnsAndFitsTheScreen(entry: ImportEntry) throws {
            let settings = hiddenWindow(size: MacSettingsTabs.size, styleMask: [.titled], appearance: .aqua)
            defer { settings.close() }
            let screen = CGSize(width: 1280, height: 700)
            let size = MacSheetSize.importing(
                from: entry, over: entry == .settings ? settings : nil, screenRoom: screen)
            #expect(ReviewLayout.placesQuestionsBeside(width: size.idealWidth - 2 * MacStyle.sheetMargin))
            #expect(size.idealWidth <= screen.width)
            #expect(try #require(size.idealHeight) <= screen.height)
        }
    }
#endif
