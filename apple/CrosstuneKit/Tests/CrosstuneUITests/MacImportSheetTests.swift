#if os(macOS)
    import AppKit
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

        @Test(arguments: [(CGSize(width: 1400, height: 1000), true), (CGSize(width: 760, height: 560), false)])
        func thePersonCanResizeASheetThatFitsItsWindow(size: CGSize, placesQuestionsBeside: Bool) async throws {
            let window = hiddenWindow(size: size, styleMask: [.titled, .resizable], appearance: .aqua)
            defer {
                window.contentView = nil
                window.close()
            }
            window.contentView = NSHostingView(
                rootView: SheetOpener(size: .importing(over: size)).frame(width: size.width, height: size.height))
            window.orderBack(nil)
            try await eventually { window.attachedSheet != nil }
            let sheet = try #require(window.attachedSheet)

            #expect(sheet.styleMask.contains(.resizable))
            #expect(sheet.frame.width <= size.width)
            #expect(sheet.frame.height <= size.height)
            let contentWidth = sheet.frame.width - 2 * MacStyle.sheetMargin
            #expect(ReviewLayout.placesQuestionsBeside(width: contentWidth) == placesQuestionsBeside)
        }
    }
#endif
