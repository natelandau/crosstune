import CoreGraphics
import CrosstuneDesign
import Testing

@testable import CrosstuneUI

struct PadStyleTests {
    @Test func contentColumnIsAThirdOfAWideWindowAndNeverBelowItsFloor() {
        let wide: CGFloat = 1_200
        #expect(PadStyle.contentColumnWidth(in: wide) == wide / 3)
        #expect(PadStyle.contentColumnWidth(in: PadStyle.contentColumnMinWidth) == PadStyle.contentColumnMinWidth)
        #expect(PadStyle.contentColumnWidth(in: 600) == PadStyle.contentColumnMinWidth)
    }

    @Test func bottomBarMeetsTheTouchTarget() {
        #expect(PadStyle.bottomBarHeight >= minimumTapTarget)
    }

    @Test(arguments: [(true, Palette.Token.surface), (false, .pageBackground)])
    func onlyTheLeftmostColumnSitsOnSurface(isLeftmost: Bool, role: Palette.Token) {
        #expect(ColumnTint.background(isLeftmost: isLeftmost) == role)
    }

    @Test(arguments: [(true, true, true), (true, false, false), (false, true, false), (false, false, false)])
    func onlyASelectedRowInTheLeftmostColumnTakesTheTint(isSelected: Bool, isLeftmost: Bool, tints: Bool) {
        #expect(ColumnTint.tintsSelection(isSelected: isSelected, isLeftmost: isLeftmost) == tints)
    }
}
