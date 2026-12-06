import CrosstuneAnalytics
import CrosstuneTestSupport
import Foundation
import SwiftUI
import Testing

@testable import CrosstuneAuth
@testable import CrosstuneUI

struct WelcomeTests {
    @Test func theCarouselStopsAtTheEnds() {
        var carousel = WelcomeCarousel()
        carousel.previous()
        #expect(carousel.current == .intro)
        for _ in 1..<WelcomeSlide.allCases.count { carousel.next() }
        #expect(carousel.current == .tuner)
        carousel.next()
        #expect(carousel.current == .tuner)
        carousel.show(.catalog)
        #expect(carousel.current == .catalog)
        carousel.previous()
        #expect(carousel.current == .intro)
    }

    @Test func thePictureFitsItsPaneWithinItsBounds() {
        let fitted = WelcomeLayout.pictureUnit(pane: CGSize(width: 560, height: 900), reserved: 220, minimum: 12)
        #expect(abs(fitted - 17) < 0.001)
        #expect(WelcomeLayout.pictureUnit(pane: CGSize(width: 300, height: 900), reserved: 220, minimum: 12) == 12)
        #expect(WelcomeLayout.pictureUnit(pane: CGSize(width: 2000, height: 2000), reserved: 220, minimum: 12) == 30)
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
        #expect(
            sink.captures == [
                .init(
                    name: "account_offer_answered",
                    properties: ["place": .string("welcome"), "answer": .string("not_now")])
            ])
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
