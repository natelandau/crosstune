import CrosstuneAnalytics
import CrosstuneStore
import CrosstuneTestSupport
import Testing

@testable import CrosstuneUI

@MainActor
@Suite struct AccountOfferTests {
    private let sink = RecordingAnalyticsSink()

    @Test func saveAudioWithoutAnAccountOpensTheOffer() async throws {
        let store = try TemporaryRoot().open(CrosstuneStore.deviceStoreID)
        let model = TuneModel(store: store, tuneID: "t1")

        await model.addRecordingFromLink("l1")

        #expect(model.accountOffer?.title == "Save audio with a free account")
        #expect(
            model.accountOffer?.body
                == "The audio is downloaded and kept by Crosstune's server, so saving it needs an account.")
        #expect(model.accountOffer?.place == .saveAudio)
    }

    @Test func reportsOneShownAndOneAnswer() {
        let model = AccountOfferModel(offer: .saveAudio, analytics: sink.client)

        model.shown()
        model.shown()
        model.answered(.notNow)
        model.answered(.dismissed)

        #expect(
            sink.captures == [
                .init(name: "account_offer_shown", properties: ["place": .string("save_audio")]),
                .init(
                    name: "account_offer_answered",
                    properties: ["place": .string("save_audio"), "answer": .string("not_now")]),
            ])
    }
}
