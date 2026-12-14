#if os(macOS)
    import AppKit
    import SwiftUI
    import Testing

    @testable import CrosstuneDesign

    @MainActor struct SwipeBlockTests {
        private func size(title: String) -> CGSize {
            let action = SwipeAction(id: title, title: title, systemImage: "trash", fill: .neutralFill) {}
            let host = NSHostingView(rootView: SwipeBlock(action: action).fixedSize(horizontal: false, vertical: true))
            let window = hiddenWindow(size: CGSize(width: 200, height: 400), styleMask: [], appearance: .aqua)
            defer { window.close() }
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }

        /// A title too wide for one line takes a second line in a block of the same width, rather
        /// than being cut short, so every word of it stays readable at large text sizes.
        @Test func titleWrapsInsteadOfTruncating() {
            let short = size(title: "Edit")
            let long = size(title: "Remove from the tune list")
            #expect(long.width == SwipeSettle.blockWidth)
            #expect(short.width == SwipeSettle.blockWidth)
            #expect(long.height > short.height)
        }

        /// A one-word title too wide for the block shrinks to fit on one line, rather than
        /// breaking in the middle of the word.
        @Test func oneWordShrinksInsteadOfSplitting() {
            let short = size(title: "Edit")
            let wide = size(title: "Unarchivedtunes")
            #expect(wide.height <= short.height)
        }
    }
#endif
