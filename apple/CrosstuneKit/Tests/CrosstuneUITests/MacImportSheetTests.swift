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
