import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@Suite struct DevicePlanTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func deviceWithoutPremiumIsFree() {
        let plan = Plan.forDevice(nil, now: now)
        #expect(plan.kind == .free)
        #expect(plan.recordingLimit == BuiltInLimits.freeRecordings)
        #expect(plan.hadPremium == false)
    }

    @Test func devicePremiumLapsesAtExpiry() {
        let expiry = now.addingTimeInterval(60)
        let premium = DevicePremium(active: true, expiresAt: expiry, checkedAt: now)
        #expect(Plan.forDevice(premium, now: expiry.addingTimeInterval(-1)).kind == .premium)
        let lapsed = Plan.forDevice(premium, now: expiry)
        #expect(lapsed.kind == .free)
        #expect(lapsed.hadPremium)
        // The store's own answer after the lapse: inactive, with the past end date.
        let reported = DevicePremium(active: false, expiresAt: expiry, checkedAt: expiry)
        #expect(Plan.forDevice(reported, now: expiry).hadPremium)
        let neverSubscribed = DevicePremium(active: false, expiresAt: nil, checkedAt: now)
        #expect(Plan.forDevice(neverSubscribed, now: now).hadPremium == false)
        #expect(PlanRules.nextChange(devicePremium: premium, now: now) == expiry)
        #expect(PlanRules.nextChange(devicePremium: premium, now: expiry) == nil)
    }

    @Test func inactiveOrOpenEndedPremium() {
        #expect(Plan.forDevice(DevicePremium(active: false, expiresAt: nil, checkedAt: now), now: now).kind == .free)
        #expect(Plan.forDevice(DevicePremium(active: true, expiresAt: nil, checkedAt: now), now: now).kind == .premium)
    }

    @Test func everyDeviceRecordingCounts() {
        let rows = acceptedRecordings(6).map { recording in
            var unaccepted = recording
            unaccepted.serverSeq = 0
            return unaccepted
        }
        let playing = PlayingRecordings.from(rows, limit: 5, countsUnaccepted: true)
        #expect(playing.counted == 6)
        #expect(playing.plays("r5"))
        #expect(playing.holdsBack("r6"))
    }

    @Test func deviceCannotSplit() {
        let premium = Plan.forDevice(DevicePremium(active: true, expiresAt: nil, checkedAt: now), now: now)
        let playing = PlayingRecordings.from(
            acceptedRecordings(1), limit: premium.recordingLimit, countsUnaccepted: true)
        #expect(playing.canSplit == false)
        #expect(PlayingRecordings.from(acceptedRecordings(1), limit: nil).canSplit)
    }
}
