#if os(macOS)
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    @MainActor
    struct MediaRowRetryTests {
        /// Retry takes no room beside the text at the accessibility sizes.
        @Test(arguments: [(DynamicTypeSize.large, true), (.accessibility5, false)])
        func narrowsTheTextOnlyBelowTheAccessibilitySizes(textSize: DynamicTypeSize, narrows: Bool) {
            func width(retry: MediaRow.Retry?) -> CGFloat {
                let row = MediaRow(
                    glyph: .play, title: "A recording with a long name", secondLine: .text("0:42"), retry: retry)
                return hostedSize(row, textSize: textSize).width
            }
            let widened = width(retry: MediaRow.Retry(name: "Retry Jam") {}) > width(retry: nil)
            #expect(widened == narrows)
        }
    }
#endif
