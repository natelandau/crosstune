import Testing

@testable import CrosstuneUI

struct IsolateReadoutTests {
    @Test(arguments: [
        (-100, 100, RecordingScreenText.stereoEverything),
        (-40, -10, "\(RecordingScreenText.stereoLeftOfCenter), \(RecordingScreenText.stereoMedium)"),
        (-5, 5, "\(RecordingScreenText.stereoCenter), \(RecordingScreenText.stereoNarrow)"),
        (60, 100, "\(RecordingScreenText.stereoRight), \(RecordingScreenText.stereoMedium)"),
        (-100, 0, "\(RecordingScreenText.stereoLeftOfCenter), \(RecordingScreenText.stereoWide)"),
    ])
    func readsWhereTheStereoRangeSitsAndHowWideItIs(start: Int, end: Int, text: String) {
        #expect(IsolateReadout.stereo(start: start, end: end) == text)
    }

    @Test(arguments: [
        (0, RecordingScreenText.stereoCenter),
        (9, RecordingScreenText.stereoCenter),
        (10, RecordingScreenText.stereoRightOfCenter),
        (-59, RecordingScreenText.stereoLeftOfCenter),
        (-60, RecordingScreenText.stereoLeft),
        (100, RecordingScreenText.stereoRight),
    ])
    func readsAPlaceInTheStereoPicture(pan: Int, text: String) {
        #expect(IsolateReadout.position(Double(pan)) == text)
    }

    @Test(arguments: [
        (-35, "\(RecordingScreenText.stereoLeftOfCenter), \(RecordingScreenText.stereoLeftBy(35))"),
        (35, "\(RecordingScreenText.stereoRightOfCenter), \(RecordingScreenText.stereoRightBy(35))"),
        (0, RecordingScreenText.stereoCenter),
    ])
    func readsAStereoEdgeAsItsPlaceAndItsUnitsOffCenter(pan: Int, text: String) {
        #expect(IsolateReadout.stereoEdge(pan) == text)
    }

    @Test func readsHzUnderAKilohertzAndKHzToATenthAboveIt() {
        #expect(IsolateReadout.frequency(low: 200, high: 4100) == "200 Hz to 4.1 kHz")
        #expect(IsolateReadout.frequency(low: 40, high: 16000) == "40 Hz to 16 kHz")
    }

    @Test func dropsAZeroTenth() {
        #expect(IsolateReadout.hz(1000) == "1 kHz")
        #expect(IsolateReadout.hz(999) == "999 Hz")
    }

    @Test func roundsAHalfTenthUpSoEveryClientReadsTheSame() {
        #expect(IsolateReadout.hz(1150) == "1.2 kHz")
        #expect(IsolateReadout.hz(4050) == "4.1 kHz")
        #expect(IsolateReadout.hz(9950) == "10 kHz")
        #expect(IsolateReadout.hz(15950) == "16 kHz")
    }
}
