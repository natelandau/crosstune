import Testing

@testable import CrosstuneDesign

struct ValueSliderTests {
    @Test func snapsNearTheDefault() {
        #expect(DefaultSnap.snapped(97.5, toward: 100, in: 50...125) == 100)
        #expect(DefaultSnap.snapped(95, toward: 100, in: 50...125) == 95)
    }

    @Test func clampsToTheRange() {
        #expect(DefaultSnap.snapped(200, toward: 100, in: 50...125) == 125)
        #expect(DefaultSnap.snapped(0, toward: 100, in: 50...125) == 50)
    }
}
