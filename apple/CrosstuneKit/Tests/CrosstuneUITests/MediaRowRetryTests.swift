#if os(macOS)
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    @MainActor
    struct MediaRowRetryTests {
        /// A row that plays first says so after its own state, so a locked row keeps its words.
        @Test func aPinnedRowSaysItPlaysFirstAndKeepsItsState() {
            let row = MediaRow(
                glyph: .play, title: "Jam", secondLine: .text("0:42"), spokenState: "Over the limit", isPinned: true)
            let name = row.controlNames.first ?? ""
            #expect(name.contains("Over the limit"))
            #expect(name.contains(PlaySourceText.playsFirst))
        }
    }
#endif
