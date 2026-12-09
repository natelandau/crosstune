import CrosstuneDesign
import SwiftUI
import Testing

@testable import CrosstuneUI

@MainActor
struct PracticeLayoutTests {
    @Test func compactHeightHasTheLowerFloor() {
        let compact = PracticeLayout.waveformFloor(isCompactHeight: true)
        #expect(compact < PracticeLayout.waveformFloor(isCompactHeight: false))
    }

    @Test func aTallWindowStopsTheWaveformAtTheCap() {
        #expect(PracticeLayout.waveformHeight(spare: 900, isCompactHeight: false) == PracticeLayout.waveformCap)
        #expect(PracticeLayout.waveformHeight(spare: 900, isCompactHeight: true) == PracticeLayout.waveformCap)
    }

    @Test func aShortWindowGivesTheWaveformTheLeftover() {
        let floor = PracticeLayout.waveformFloor(isCompactHeight: false)
        #expect(PracticeLayout.waveformHeight(spare: 10, isCompactHeight: false) == floor + 10)
    }

    @Test(arguments: [false, true])
    func theWaveformNeverShrinksBelowItsFloor(isCompactHeight: Bool) {
        let floor = PracticeLayout.waveformFloor(isCompactHeight: isCompactHeight)
        #expect(PracticeLayout.waveformHeight(spare: -200, isCompactHeight: isCompactHeight) == floor)
        #expect(PracticeLayout.waveformHeight(spare: nil, isCompactHeight: isCompactHeight) == floor)
    }

    @Test(arguments: 0..<6)
    func loopHandlesAreTheBrandColorWhateverTheLoopColor(slot: Int) {
        #expect(Palette.brand != Palette.loop(slot, scheme: .dark))
    }

    #if os(macOS)
        /// The player sits on the page's margins, as the tune page does.
        @Test func playerUsesThePageMargin() throws {
            let file = SourceScan.url(of: "RecordingScreen/PlayerLayout.swift")
            let mac = SourceScan.macOSRegions(of: SourceScan.withoutComments(try SourceScan.text(at: file)))
            #expect(mac.contains("MacStyle.pageMargin"))
            #expect(mac.contains("MacStyle.sheetMargin") == false)
        }
    #endif
}
