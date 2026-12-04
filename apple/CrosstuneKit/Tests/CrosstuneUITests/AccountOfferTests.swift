import CrosstuneAPI
import CrosstuneAnalytics
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import HTTPTypes
import OpenAPIRuntime
import Testing

@testable import CrosstuneSync
@testable import CrosstuneUI

@MainActor
@Suite struct AccountOfferTests {
    private let sink = RecordingAnalyticsSink()

    @Test func saveAudioWithoutAnAccountOpensTheOfferAndWritesNothing() async throws {
        let root = TemporaryRoot()
        let store = try root.open(CrosstuneStore.deviceStoreID)
        let model = TuneModel(store: store, tuneID: "t1")

        await model.addRecordingFromLink("l1")

        #expect(model.accountOffer?.title == AccountOffer.saveAudioTitle)
        #expect(model.accountOffer?.body == AccountOffer.saveAudioBody)
        #expect(model.accountOffer?.place == .saveAudio)
        let written = try await store.read { db in
            try Recording.fetchCount(db) + (try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM outbox") ?? 0)
        }
        #expect(written == 0)
    }

    @Test func reportsOneShownAndOneAnswer() async {
        let model = AccountOfferModel(place: .saveAudio, analytics: sink.client, store: nil)

        await model.shown()
        await model.shown()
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
