import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

struct PlanTextTests {
    private static let locale = Locale(identifier: "en_US")
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()
    private static let now = Date(timeIntervalSince1970: 1_791_633_600)  // 2026-10-10 12:00 GMT

    @Test(arguments: [
        (
            PlanText.lastPlaceFilled(5),
            "You have 5 of 5 free recordings. Delete one to make room, or get Premium for 3\u{00A0}GB, about 800 recordings."
        ),
        (PlanText.notAdded(1, 5), "1 file was not added. Your free plan holds 5 recordings."),
        (PlanText.notAdded(3, 5), "3 files were not added. Your free plan holds 5 recordings."),
    ])
    func wordsTheFreePlanRecordingLimit(actual: String, expected: String) {
        #expect(actual.contains(expected))
    }

    @Test func savesSeventeenPercentOnTheStorePrices() {
        #expect(PlanText.saving(annual: 49.99, monthly: 4.99) == 17)
        #expect(PlanText.saving(annual: 59.88, monthly: 4.99) == nil)
        #expect(PlanText.saving(annual: 70, monthly: 4.99) == nil)
    }

    @Test func roundsTheSavingToTheNearestWholePercent() {
        // Against twelve months at 10: 114 saves 5%, 114.6 saves 4.5%, which rounds up, and 114.61
        // saves 4.49%.
        #expect(PlanText.saving(annual: 114, monthly: 10) == 5)
        #expect(PlanText.saving(annual: 114.6, monthly: 10) == 5)
        #expect(PlanText.saving(annual: 114.61, monthly: 10) == 4)
        // Half a percent rounds up to the one percent the badge needs; under it shows nothing.
        #expect(PlanText.saving(annual: 119.4, monthly: 10) == 1)
        #expect(PlanText.saving(annual: 119.41, monthly: 10) == nil)
    }

    @Test func savesNothingAgainstAFreeOrNegativeMonth() {
        #expect(PlanText.saving(annual: 49.99, monthly: 0) == nil)
        #expect(PlanText.saving(annual: 49.99, monthly: -4.99) == nil)
    }

    @Test func statesTheRenewalTermsForEachPeriod() {
        let tail =
            "renewing automatically until you cancel. Cancel anytime in your Apple Account settings, at least 24 hours before the renewal date."
        #expect(PlanText.renewalTerms(price: "$49.99", period: .annual) == "$49.99 a year, \(tail)")
        #expect(PlanText.renewalTerms(price: "$4.99", period: .monthly) == "$4.99 a month, \(tail)")
    }

    @Test func linksToTheSitesTermsAndPrivacyPages() {
        #expect(PlanText.termsURL == "https://crosstune.app/terms")
        #expect(PlanText.privacyURL == "https://crosstune.app/privacy")
    }

    @Test func namesThePlanByKind() {
        #expect(PlanText.name(.unknown) == nil)
        #expect(PlanText.name(Plan(kind: .free)) == "Free")
        #expect(PlanText.name(Plan(kind: .premium, source: .trial)) == "Premium")
        #expect(PlanText.name(Plan(kind: .premium, source: .comp)) == "Premium")
        #expect(PlanText.name(Plan(kind: .premium, source: .apple)) == "Premium")
    }

    @Test func detailsAGrantByItsEndOrNotAtAll() {
        let comp = Plan(kind: .premium, source: .comp, premiumEndsAt: Self.now)
        #expect(
            PlanText.detail(comp, now: Self.now, calendar: Self.calendar, locale: Self.locale) == "Ends Oct 10, 2026")
        let open = Plan(kind: .premium, source: .comp)
        #expect(PlanText.detail(open, now: Self.now, calendar: Self.calendar, locale: Self.locale) == nil)
        #expect(PlanText.detail(.unknown, now: Self.now) == nil)
    }

    /// Only a free account has a limit to count against.
    @Test(
        arguments: [
            (held: 0, limit: 5, count: PlanText.planCount(0, 5)), (5, 5, PlanText.planCount(5, 5)),
            (7, 5, PlanText.overLimitCount(5, 7)), (7, nil, nil),
        ] as [(held: Int, limit: Int?, count: String?)])
    func detailsAFreePlanByItsRecordings(held: Int, limit: Int?, count: String?) {
        let playing = PlayingRecordings.from(acceptedRecordings(held), limit: limit)
        #expect(PlanText.detail(Plan(kind: .free, recordingLimit: limit), playing: playing, now: Self.now) == count)
    }

    /// With no account the row counts nothing and its help names no synced storage, which a device
    /// without an account has none of.
    @Test func aDeviceWithoutAnAccountDetailsNoCount() {
        let plan = Plan(kind: .free, recordingLimit: 5)
        let playing = PlayingRecordings.from(acceptedRecordings(2), limit: 5)
        #expect(PlanText.detail(plan, playing: playing, isDevice: true, now: Self.now) == nil)
        #expect(
            PlanText.freeHelp(5, isDevice: true)
                == "Free includes your tunes, scans, and 5 recordings. Premium adds unlimited recordings.")
        #expect(PlanText.freeHelp(5, isDevice: false) == PlanText.freeHelp(5))
    }

    /// The place a recording under way takes. Another device can fill the last one meanwhile.
    @Test(
        arguments: [
            (held: 4, limit: 5, place: PlanText.recordingPlace(5, 5)), (5, 5, nil), (4, nil, nil),
        ] as [(held: Int, limit: Int?, place: String?)])
    func namesThePlaceOfTheNextRecording(held: Int, limit: Int?, place: String?) {
        #expect(PlanText.nextPlace(.from(acceptedRecordings(held), limit: limit)) == place)
    }

    @Test(arguments: [PlanSource.apple, .stripe])
    func detailsASubscriptionAsThePlanSheetDoes(source: PlanSource) {
        let later = Self.now.addingTimeInterval(3600)
        let renewing = Plan(kind: .premium, source: source, premiumEndsAt: later, autoRenews: true)
        #expect(
            PlanText.detail(renewing, now: Self.now, calendar: Self.calendar, locale: Self.locale)
                == "Renews Oct 10, 2026")
        let inLeeway = Plan(kind: .premium, source: source, premiumEndsAt: Self.now, autoRenews: true)
        #expect(PlanText.detail(inLeeway, now: Self.now, calendar: Self.calendar, locale: Self.locale) == nil)
        let lapsing = Plan(kind: .premium, source: source, premiumEndsAt: Self.now, autoRenews: false)
        #expect(
            PlanText.detail(lapsing, now: Self.now, calendar: Self.calendar, locale: Self.locale)
                == "Ends Oct 10, 2026")
    }

    @Test func measuresTheUsageAgainstThePlansQuota() {
        let reported = StorageUsage(usedBytes: 1, quotaBytes: 900, maxFileBytes: 1)
        #expect(reported.measured(against: Plan(kind: .premium, quotaBytes: 50)).quotaBytes == 50)
        #expect(reported.measured(against: Plan(kind: .premium)) == reported)
        #expect(reported.measured(against: .unknown) == reported)
        // A lapsed account's report can still hold the quota from before.
        #expect(reported.measured(against: Plan(kind: .free, quotaBytes: 50)).quotaBytes == 50)
    }
}
