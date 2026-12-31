import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

@MainActor
struct WalkthroughTests {
    private func freshDefaults() -> UserDefaults {
        let name = "WalkthroughTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func aNewDeviceHasNotSeenTheWalkthrough() {
        #expect(WalkthroughHistory(defaults: freshDefaults()).seen == false)
    }

    @Test func markingItSeenLasts() {
        let defaults = freshDefaults()
        WalkthroughHistory(defaults: defaults).markSeen()
        #expect(WalkthroughHistory(defaults: defaults).seen)
    }

    @Test(arguments: [
        (userID: "user_1" as String?, startedWithoutAccount: false, seen: true),
        (userID: nil, startedWithoutAccount: true, seen: true),
        (userID: nil, startedWithoutAccount: false, seen: false),
    ])
    func aDeviceThatWasInUseCountsAsSeen(userID: String?, startedWithoutAccount: Bool, seen: Bool) {
        let remembered = RememberedUser(defaults: freshDefaults())
        remembered.userID = userID
        remembered.startedWithoutAccount = startedWithoutAccount
        let history = WalkthroughHistory(defaults: freshDefaults())
        history.adoptDeviceInUse(remembered)
        #expect(history.seen == seen)
    }

    @Test(arguments: [
        (phase: AccountSession.Phase.signedIn(userID: "user_1", confirmed: true), seen: true),
        (phase: .signedIn(userID: "user_1", confirmed: false), seen: true),
        (phase: .signedOut, seen: false),
        (phase: .loading, seen: false),
        (phase: .device, seen: false),
    ])
    func aCompletedSignInMarksItSeen(phase: AccountSession.Phase, seen: Bool) {
        let history = WalkthroughHistory(defaults: freshDefaults())
        history.sessionPhaseChanged(phase)
        #expect(history.seen == seen)
    }

    @Test func thePagerStopsAtTheEnds() {
        var pager = WalkthroughPager()
        pager.previous()
        #expect(pager.current == .opening)
        for _ in 1..<WalkthroughPage.allCases.count { pager.next() }
        #expect(pager.current == .start)
        pager.next()
        #expect(pager.current == .start)
        pager.previous()
        #expect(pager.current == .practice)
    }

    @Test func theFiltersNarrowTheSampleInTurn() {
        #expect(WalkthroughSample.tunes(at: .all) == WalkthroughSample.tunes)
        for (wider, narrower) in zip(FilterStep.allCases, FilterStep.allCases.dropFirst()) {
            let before = WalkthroughSample.tunes(at: wider)
            let after = WalkthroughSample.tunes(at: narrower)
            #expect(after.count < before.count, "\(narrower) keeps every tune \(wider) listed")
            #expect(after.allSatisfy(before.contains), "\(narrower) lists a tune \(wider) left out")
            let filters = WalkthroughSample.filterChips.filter { $0.isOn(at: narrower) }.compactMap(\.filter)
            #expect(after.allSatisfy { tune in filters.allSatisfy { $0.keeps(tune) } })
        }
    }

    @Test func theFiltersEndOnTheFollowedTune() {
        #expect(WalkthroughSample.tunes(at: .learning).map(\.name) == [WalkthroughSample.featured.name])
    }

    @Test func theTimelineStepIsAFunctionOfElapsedTime() {
        let timeline = WalkthroughTimeline(steps: [.seconds(1), .seconds(2)])
        #expect(timeline.step(at: .zero) == 0)
        #expect(timeline.step(at: .milliseconds(1500)) == 1)
        #expect(timeline.step(at: .seconds(5)) == 2)
    }

    @Test func thePlayheadWrapsAtTheEndOfTheWaveform() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let playhead = PracticePlayhead.still(at: 0).moving(
            at: start, speedPercent: 100, sweep: .seconds(10), loop: nil)
        #expect(abs(playhead.share(at: start.addingTimeInterval(4)) - 0.4) < 1e-9)
        #expect(abs(playhead.share(at: start.addingTimeInterval(13)) - 0.3) < 1e-9)
    }

    @Test func aSlowerSpeedKeepsThePlayheadsPlaceAndMovesItLess() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let full = PracticePlayhead.still(at: 0).moving(at: start, speedPercent: 100, sweep: .seconds(10), loop: nil)
        let slowedAt = start.addingTimeInterval(2)
        let slowed = full.moving(at: slowedAt, speedPercent: 50, sweep: .seconds(10), loop: nil)
        #expect(abs(slowed.share(at: slowedAt) - 0.2) < 1e-9)
        #expect(abs(slowed.share(at: slowedAt.addingTimeInterval(2)) - 0.3) < 1e-9)
    }

    @Test func aLoopMovesThePlayheadToItsStartAndRepeatsInside() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let loop = 0.5...0.75
        let looping = PracticePlayhead.still(at: 0.1).moving(
            at: start, speedPercent: 100, sweep: .seconds(10), loop: loop)
        #expect(looping.share(at: start) == 0.5)
        #expect(abs(looping.share(at: start.addingTimeInterval(3)) - 0.55) < 1e-9)
        let inside = PracticePlayhead.still(at: 0.6).moving(
            at: start, speedPercent: 100, sweep: .seconds(10), loop: loop)
        #expect(inside.share(at: start) == 0.6)
    }
}

@MainActor
struct WalkthroughModelTests {
    @MainActor final class Starts {
        var count = 0
    }

    private let sink = RecordingAnalyticsSink()
    private let defaults: UserDefaults = {
        let name = "WalkthroughModelTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }()

    /// A model past its welcome screen, unless `welcomed` is false, so a test starts on its
    /// first page.
    private func model(starts: Starts = Starts(), welcomed: Bool = true) -> WalkthroughModel {
        let model = WalkthroughModel(
            analytics: sink.client, history: WalkthroughHistory(defaults: defaults),
            pause: { _ in true }, start: { starts.count += 1 })
        if welcomed { model.endWelcome() }
        return model
    }

    private let offerShown = RecordingAnalyticsSink.Capture(
        name: "account_offer_shown", properties: ["place": .string("welcome")])
    private let notNow = RecordingAnalyticsSink.Capture(
        name: "account_offer_answered", properties: ["place": .string("welcome"), "answer": .string("not_now")])

    private func viewed(_ page: String) -> RecordingAnalyticsSink.Capture {
        .init(name: "walkthrough_page_viewed", properties: ["page": .string(page)])
    }

    private func pageToStart(_ model: WalkthroughModel) {
        while model.page != .start { model.next() }
    }

    @Test func startMarksTheWalkthroughSeenAndStarts() {
        let starts = Starts()
        let model = model(starts: starts)
        pageToStart(model)
        model.start()
        #expect(starts.count == 1)
        #expect(WalkthroughHistory(defaults: defaults).seen)
        #expect(sink.captures.last == notNow)
    }

    @Test func theStartPageShowsTheWelcomeAccountOffer() async {
        let model = model()
        await model.pageShown()
        #expect(!sink.captures.contains(offerShown))
        pageToStart(model)
        await model.pageShown()
        await model.pageShown()
        #expect(sink.captures.filter { $0 == offerShown }.count == 1)
    }

    @Test func signInAloneLeavesItUnseen() {
        let model = model()
        model.next()
        model.signIn()
        model.authMode = nil
        #expect(WalkthroughHistory(defaults: defaults).seen == false)
        #expect(
            sink.captures.last
                == .init(name: "walkthrough_sign_in_chosen", properties: ["page": .string("key_and_tuning")]))
    }

    @Test func skipMarksTheWalkthroughSeenAndStartsWithoutAnAccount() {
        let starts = Starts()
        let model = model(starts: starts)
        for _ in 0..<3 { model.next() }
        model.skip()
        #expect(starts.count == 1)
        #expect(WalkthroughHistory(defaults: defaults).seen)
        #expect(sink.captures.contains(.init(name: "walkthrough_skipped", properties: ["page": .string("recording")])))
        #expect(!sink.captures.contains(notNow))
    }

    @Test func eachPageShownIsReported() {
        let model = model()
        model.appeared()
        model.appeared()
        model.next()
        model.previous()
        #expect(sink.captures == [viewed("catalog"), viewed("key_and_tuning"), viewed("catalog")])
    }

    @Test func theWalkthroughOpensOnTheWelcomeScreenThenTheFirstPage() async {
        let model = model(welcomed: false)
        #expect(model.step == .welcome)
        model.next()
        #expect(await model.holdWelcome())
        model.endWelcome()
        #expect(model.step == .page)
        #expect(model.page == .opening)
    }

    @Test func skipShowsOnlyOnThePagesBeforeTheStartPage() {
        let model = model(welcomed: false)
        #expect(model.showsSkip == false)
        model.endWelcome()
        #expect(model.showsSkip)
        pageToStart(model)
        #expect(model.showsSkip == false)
    }

    @Test func backHidesOnTheWelcomeScreenThenFollowsThePage() {
        let model = model(welcomed: false)
        #expect(model.showsBack == false)
        model.endWelcome()
        #expect(model.showsBack == model.page.showsBack)
        model.next()
        #expect(model.showsBack == model.page.showsBack)
    }

    @Test(arguments: [
        (WalkthroughPage.opening, false), (.keyAndTuning, true), (.everything, true),
        (.recording, true), (.practice, true), (.start, true),
    ])
    func backShowsFromTheSecondPage(page: WalkthroughPage, shows: Bool) {
        #expect(page.showsBack == shows)
    }

    @Test func aDotJumpsToItsPageAndReportsIt() {
        let model = model()
        model.show(.recording)
        #expect(model.page == .recording)
        #expect(sink.captures == [viewed("recording")])
    }

    @Test func aJumpToTheCurrentPageReportsNothing() {
        let model = model()
        model.show(.opening)
        #expect(model.page == .opening)
        #expect(sink.captures.isEmpty)
    }

    @Test func aJumpDoesNothingOnTheWelcomeScreen() {
        let model = model(welcomed: false)
        model.show(.practice)
        model.endWelcome()
        #expect(model.page == .opening)
        #expect(sink.captures.isEmpty)
    }

    @Test func noPageIsReportedUntilTheWelcomeScreenEnds() {
        let model = model(welcomed: false)
        model.appeared()
        #expect(sink.captures.isEmpty)
        model.endWelcome()
        model.appeared()
        #expect(sink.captures == [viewed("catalog")])
    }
}
