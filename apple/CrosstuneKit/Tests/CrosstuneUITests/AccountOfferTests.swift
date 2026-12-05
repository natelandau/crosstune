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

        #expect(model.accountOffer?.title == AccountOffer.saveArchiveRecordingTitle)
        #expect(model.accountOffer?.body == AccountOffer.saveArchiveRecordingBody)
        #expect(model.accountOffer?.place == .saveArchiveRecording)
        let written = try await store.read { db in
            try Recording.fetchCount(db) + (try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM outbox") ?? 0)
        }
        #expect(written == 0)
    }

    @Test func reportsOneShownAndOneAnswer() async {
        let model = AccountOfferModel(place: .saveArchiveRecording, analytics: sink.client, store: nil)

        await model.shown()
        await model.shown()
        model.answered(.notNow)
        model.answered(.dismissed)

        #expect(
            sink.captures == [
                .init(name: "account_offer_shown", properties: ["place": .string("save_archive_recording")]),
                .init(
                    name: "account_offer_answered",
                    properties: ["place": .string("save_archive_recording"), "answer": .string("not_now")]),
            ])
    }
}
