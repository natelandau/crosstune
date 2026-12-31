import CoreGraphics
import Testing

@testable import CrosstuneDesign
@testable import CrosstuneUI

@MainActor
struct LoopNameTabTests {
    struct HitCase: CustomTestStringConvertible, Sendable {
        let tabLeft: CGFloat
        let tabWidth: CGFloat
        /// Away from the waveform's ends, so nothing slides the area off center.
        let centered: Bool

        var testDescription: String { "\(tabWidth) wide at \(tabLeft) in 400" }
    }

    /// A tab narrower than the touch target, a hidden one included, takes touches across the
    /// target, centered on it, but slid inside a 400-wide waveform near its ends. A wider tab
    /// takes touches across itself.
    @Test(arguments: [
        HitCase(tabLeft: 100, tabWidth: 16, centered: true),
        HitCase(tabLeft: 100, tabWidth: 0, centered: true),
        HitCase(tabLeft: 100, tabWidth: 60, centered: true),
        HitCase(tabLeft: 380, tabWidth: 16, centered: false),
        HitCase(tabLeft: 10, tabWidth: 16, centered: false),
    ])
    func aTabTakesTouchesAcrossTheTargetInsideTheWaveform(_ row: HitCase) {
        let span = LoopNameTab.hitSpan(tabLeft: row.tabLeft, tabWidth: row.tabWidth, waveformWidth: 400)
        #expect(span.width >= minimumTapTarget)
        #expect(span.width >= row.tabWidth)
        if row.centered { #expect(span.start + span.width / 2 == row.tabWidth / 2) }
        #expect(row.tabLeft + span.start >= 0)
        #expect(row.tabLeft + span.start + span.width <= 400)
    }

    /// The last waveform is narrower than the field.
    @Test(arguments: [(0, 400), (220, 400), (300, 400), (390, 400), (50, 120)] as [(CGFloat, CGFloat)])
    func theRenameFieldStaysInsideTheWaveform(tabLeft: CGFloat, waveformWidth: CGFloat) {
        let offset = LoopNameField.offset(tabLeft: tabLeft, waveformWidth: waveformWidth)
        #expect(offset >= 0)
        if waveformWidth > LoopNameField.width { #expect(offset + LoopNameField.width <= waveformWidth) }
    }
}
