import CoreGraphics
import Testing

@testable import CrosstuneDesign
@testable import CrosstuneUI

@MainActor
struct LoopNameTabTests {
    struct RoomCase: CustomTestStringConvertible, Sendable {
        let maxWidth: CGFloat
        let ellipsisWidth: CGFloat
        let hasRoom: Bool

        var testDescription: String { "\(maxWidth) wide, ellipsis \(ellipsisWidth): \(hasRoom)" }
    }

    /// A tab shows only when its padding and an ellipsis fit; the padding is 8 on each side.
    @Test(arguments: [
        RoomCase(maxWidth: 0, ellipsisWidth: 12, hasRoom: false),
        RoomCase(maxWidth: 27, ellipsisWidth: 12, hasRoom: false),
        RoomCase(maxWidth: 28, ellipsisWidth: 12, hasRoom: true),
        RoomCase(maxWidth: 29, ellipsisWidth: 12, hasRoom: true),
        RoomCase(maxWidth: 40, ellipsisWidth: 30, hasRoom: false),
    ])
    func aTabHidesWhenAnEllipsisDoesNotFit(_ row: RoomCase) {
        #expect(LoopNameTab.hasRoom(maxWidth: row.maxWidth, ellipsisWidth: row.ellipsisWidth) == row.hasRoom)
    }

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

    struct OffsetCase: CustomTestStringConvertible, Sendable {
        let tabLeft: CGFloat
        let waveformWidth: CGFloat
        let offset: CGFloat

        var testDescription: String { "tab at \(tabLeft) in \(waveformWidth): \(offset)" }
    }

    /// The rename field, 180 wide, starts at its tab unless that would run past the waveform's
    /// right edge, and never starts before the left edge.
    @Test(arguments: [
        OffsetCase(tabLeft: 100, waveformWidth: 400, offset: 100),
        OffsetCase(tabLeft: 220, waveformWidth: 400, offset: 220),
        OffsetCase(tabLeft: 300, waveformWidth: 400, offset: 220),
        OffsetCase(tabLeft: 50, waveformWidth: 120, offset: 0),
    ])
    func theRenameFieldStaysInsideTheWaveform(_ row: OffsetCase) {
        #expect(LoopNameField.offset(tabLeft: row.tabLeft, waveformWidth: row.waveformWidth) == row.offset)
    }
}
