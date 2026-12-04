import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneTestSupport
import Foundation
import SwiftUI
import Testing

@testable import CrosstuneAuth
@testable import CrosstuneUI

struct WelcomeTests {
    @Test func theHeadlineNamesTheDevice() {
        #expect(WelcomeCopy.headline(for: .phone) == "The tune list in your case, rebuilt for your phone.")
        #expect(WelcomeCopy.headline(for: .pad) == "The tune list in your case, rebuilt for your iPad.")
        #expect(WelcomeCopy.headline(for: .mac) == "The tune list in your case, rebuilt for your Mac.")
    }

    @Test func theSlidesRunInOrder() {
        #expect(WelcomeSlide.allCases.map(\.name) == [.intro, .catalog, .record, .practice, .listen, .tuner])
        #expect(
            WelcomeSlide.allCases.dropFirst().map { $0.headline(for: .phone) } == [
                WelcomeCopy.catalogHeadline, WelcomeCopy.recordHeadline, WelcomeCopy.practiceHeadline,
                WelcomeCopy.listenHeadline, WelcomeCopy.tunerHeadline,
            ])
    }

    @Test func theIntroSlideNamesTheDevice() {
        #expect(WelcomeSlide.intro.headline(for: .pad) == WelcomeCopy.headline(for: .pad))
    }

    @Test func theCarouselStopsAtTheEndsAndRemembersTheFurthest() {
        var carousel = WelcomeCarousel()
        carousel.previous()
        #expect(carousel.current == .intro)
        for _ in 1..<WelcomeSlide.allCases.count { carousel.next() }
        #expect(carousel.current == .tuner)
        carousel.next()
        #expect(carousel.current == .tuner)
        carousel.show(.catalog)
        #expect(carousel.current == .catalog)
        #expect(carousel.furthest == .tuner)
        carousel.previous()
        #expect(carousel.current == .intro)
        #expect(carousel.furthest == .tuner)
    }

    @Test func thePictureYieldsAtAccessibilitySizes() {
        #expect(WelcomeLayout.showsPicture(.large))
        #expect(WelcomeLayout.showsPicture(.xxxLarge))
        #expect(WelcomeLayout.showsPicture(.accessibility1) == false)
        #expect(WelcomeLayout.showsPicture(.accessibility5) == false)
    }

    @Test func thePictureFitsItsPaneWithinItsBounds() {
        let fitted = WelcomeLayout.pictureUnit(pane: CGSize(width: 560, height: 900), reserved: 220, minimum: 12)
        #expect(abs(fitted - 17) < 0.001)
        #expect(WelcomeLayout.pictureUnit(pane: CGSize(width: 300, height: 900), reserved: 220, minimum: 12) == 12)
        #expect(WelcomeLayout.pictureUnit(pane: CGSize(width: 2000, height: 2000), reserved: 220, minimum: 12) == 30)
    }

    @Test func theColumnStageTakesTheSpareHeightWithinItsBounds() {
        // A tall phone: the stage fills the column's width and leaves height unused.
        #expect(abs(WelcomeLayout.columnUnit(width: 354, height: 810, rest: 480) - 354 / 22.4) < 0.001)
        // Less height than width: the stage takes exactly what the rest leaves.
        #expect(abs(WelcomeLayout.columnUnit(width: 354, height: 740, rest: 480) - 260 / 17) < 0.001)
        // A short phone keeps the least unit and scrolls.
        #expect(WelcomeLayout.columnUnit(width: 327, height: 620, rest: 480) == WelcomeLayout.phoneUnit)
        // Unmeasured, the stage draws at its least.
        #expect(WelcomeLayout.columnUnit(width: 354, height: 810, rest: .infinity) == WelcomeLayout.phoneUnit)
        // A wide window stops at the most.
        #expect(WelcomeLayout.columnUnit(width: 480, height: 2000, rest: 480) == WelcomeLayout.columnMaximumUnit)
    }

    @Test func onlyAWideTallWindowSplits() {
        // Full-screen iPad and an iPad mini in portrait.
        #expect(WelcomeLayout.splits(CGSize(width: 1032, height: 1376)))
        #expect(WelcomeLayout.splits(CGSize(width: 744, height: 1133)))
        // Half of a split iPad, Slide Over, an iPhone, and an iPhone held sideways.
        #expect(WelcomeLayout.splits(CGSize(width: 590, height: 834)) == false)
        #expect(WelcomeLayout.splits(CGSize(width: 320, height: 1000)) == false)
        #expect(WelcomeLayout.splits(CGSize(width: 440, height: 956)) == false)
        #expect(WelcomeLayout.splits(CGSize(width: 956, height: 440)) == false)
    }
}

@MainActor
@Suite struct WelcomeModelTests {
    private let sink = RecordingAnalyticsSink()

    @MainActor final class Starts {
        var count = 0
    }

    @Test func welcomeStartsWithoutAnAccount() {
        let starts = Starts()
        let model = WelcomeModel(analytics: sink.client) { starts.count += 1 }

        model.start()

        #expect(starts.count == 1)
        #expect(sink.captures == [.init(name: "app_started", properties: [:])])
        #expect(model.authMode == nil)
    }

    @Test func iAlreadyHaveAnAccountOpensClerksSignIn() {
        let model = WelcomeModel(analytics: sink.client) {}
        model.signIn()
        #expect(model.authMode == .signIn)
        #expect(sink.captures.isEmpty)
    }

    @Test func theCarouselNamesEachSlideAndDot() {
        #expect(WelcomeCopy.slidePosition(.intro) == "1 of 6")
        #expect(WelcomeCopy.slidePosition(.tuner) == "6 of 6")
        #expect(WelcomeCopy.dotLabel(.catalog) == "Slide 2 of 6")
    }
}
