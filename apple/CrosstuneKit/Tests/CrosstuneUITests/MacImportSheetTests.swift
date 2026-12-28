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
        private func openedSheet(
            from entry: ImportEntry, over size: CGSize
        ) async throws -> (size: CGSize, isResizable: Bool) {
            let window = hiddenWindow(size: size, styleMask: [.titled, .resizable], appearance: .aqua)
            defer {
                window.contentView = nil
                window.close()
            }
            window.contentView = NSHostingView(
                rootView: SheetOpener(size: .importing(from: entry, over: window))
                    .frame(width: size.width, height: size.height))
            window.orderBack(nil)
            try await eventually { window.attachedSheet != nil }
            let sheet = try #require(window.attachedSheet)
            return (sheet.frame.size, sheet.styleMask.contains(.resizable))
        }

        @Test(arguments: [CGSize(width: 1400, height: 1000), CGSize(width: 760, height: 560)])
        func thePersonCanResizeASheetThatFitsItsWindow(size: CGSize) async throws {
            let sheet = try await openedSheet(from: .emptyCatalog, over: size)
            #expect(sheet.isResizable)
            #expect(sheet.size.width <= size.width)
            #expect(sheet.size.height <= size.height)
        }

        @Test func aSheetFromSettingsHasRoomForTheColumnsAndFitsTheScreen() async throws {
            let screen = try #require(NSScreen.main).visibleFrame.size
            let sheet = try await openedSheet(from: .settings, over: MacSettingsTabs.size)
            #expect(ReviewLayout.placesQuestionsBeside(width: sheet.size.width - 2 * MacStyle.sheetMargin))
            #expect(sheet.size.width <= screen.width)
            #expect(sheet.size.height <= screen.height)
        }

        /// No window is the key one while another app is in front.
        @Test func aSheetHasRoomForTheColumnsWhenNoWindowIsKnown() {
            let size = MacSheetSize.importing(from: .emptyCatalog, over: nil)
            #expect(ReviewLayout.placesQuestionsBeside(width: size.idealWidth - 2 * MacStyle.sheetMargin))
        }
    }
#endif
