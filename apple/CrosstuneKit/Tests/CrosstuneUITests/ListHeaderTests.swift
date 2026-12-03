#if os(macOS)
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    @MainActor
    @Suite struct ListHeaderTests {
        /// A narrow list stands in for a large text size, since text does not scale on the Mac.
        @Test(arguments: [true, false])
        func aCountTooWideForTheListWraps(sorts: Bool) {
            func height(_ count: String) -> CGFloat {
                let choice = RecordingSortChoice(sort: .title, descending: false)
                let header = ListHeader(count: count, choice: sorts ? .constant(choice) : nil)
                return hostedSize(header, width: 60).height
            }
            // Both stack the sort under the count at this width, so only the count's lines differ. The
            // long one needs three, since two fit in the header's least height.
            #expect(height(PlanText.overLimitCount(5, 40)) > height("5 tunes"))
        }
    }
#endif
