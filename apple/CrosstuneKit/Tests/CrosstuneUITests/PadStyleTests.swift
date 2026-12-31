import CrosstuneDesign
import Testing

@testable import CrosstuneUI

struct PadStyleTests {
    @Test func bottomBarMeetsTheTouchTarget() {
        #expect(PadStyle.bottomBarHeight >= minimumTapTarget)
    }
}
