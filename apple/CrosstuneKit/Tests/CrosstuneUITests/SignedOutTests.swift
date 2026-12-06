import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneTestSupport
import Testing

@testable import CrosstuneUI

@MainActor
struct SignedOutTests {
    @MainActor final class Starts {
        var count = 0
    }

    private let sink = RecordingAnalyticsSink()

    private func model(starts: Starts = Starts()) -> SignedOutModel {
        SignedOutModel(analytics: sink.client) { starts.count += 1 }
    }

    private func answered(_ answer: String) -> RecordingAnalyticsSink.Capture {
        .init(name: "account_offer_answered", properties: ["place": .string("signed_out"), "answer": .string(answer)])
    }

    @Test(arguments: [
        (seen: false, signedOut: false, deleted: false, screen: SignedOutScreen.walkthrough),
        (seen: true, signedOut: false, deleted: false, screen: .page(.returning)),
        (seen: true, signedOut: true, deleted: false, screen: .page(.signedOut)),
        (seen: false, signedOut: true, deleted: false, screen: .page(.signedOut)),
        (seen: true, signedOut: false, deleted: true, screen: .page(.accountDeleted)),
        (seen: true, signedOut: true, deleted: true, screen: .page(.accountDeleted)),
    ])
    func theSignedOutScreenFollowsWhatHappenedThisLaunch(
        seen: Bool, signedOut: Bool, deleted: Bool, screen: SignedOutScreen
    ) {
        #expect(
            SignedOutScreen(walkthroughSeen: seen, signedOutThisLaunch: signedOut, accountDeleted: deleted) == screen)
    }

    @Test func thePageReportsTheOfferOncePerShowing() async {
        let model = model()
        await model.shown()
        await model.shown()
        #expect(sink.captures == [.init(name: "account_offer_shown", properties: ["place": .string("signed_out")])])
    }

    enum Choice: CaseIterable {
        case signIn, useWithoutAccount
    }

    @Test(arguments: [
        (choice: Choice.signIn, authMode: AuthMode?.some(.signIn), starts: 0, answer: "sign_in"),
        (choice: .useWithoutAccount, authMode: nil, starts: 1, answer: "not_now"),
    ])
    func eachButtonOpensItsPathAndAnswersTheOffer(
        choice: Choice, authMode: AuthMode?, starts expectedStarts: Int, answer: String
    ) {
        let starts = Starts()
        let model = model(starts: starts)
        switch choice {
        case .signIn: model.signIn()
        case .useWithoutAccount: model.useWithoutAccount()
        }
        #expect(model.authMode == authMode)
        #expect(starts.count == expectedStarts)
        #expect(sink.captures == [answered(answer)])
    }
}
