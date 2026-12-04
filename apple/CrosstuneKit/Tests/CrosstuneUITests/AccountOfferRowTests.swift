import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Testing

@testable import CrosstuneUI

private func addTunes(_ store: CrosstuneStore, _ ids: ClosedRange<Int>) async throws {
    try await store.write { writer in
        for index in ids {
            let id = "t\(index)"
            try writer.put(Tune(id: id, createdAt: noon, title: id))
            try writer.put(UserTune(id: "u-\(id)", createdAt: noon, tuneID: id, status: "learning"))
        }
    }
}

private func addRecordings(_ store: CrosstuneStore, _ ids: ClosedRange<Int>) async throws {
    try await store.write { writer in
        for index in ids {
            try Recording(id: "r\(index)", tuneID: nil, source: "microphone", recordedAt: noon).insert(writer.db)
        }
    }
}

private func rows(_ store: CrosstuneStore) async throws -> AccountOfferRows {
    try await store.read { try AccountOfferRows.fetch($0) }
}

@MainActor
@Suite struct AccountOfferRowTests {
    private let root = TemporaryRoot()

    @Test func catalogRowAfterTenTunesOnce() async throws {
        let store = try root.open(CrosstuneStore.deviceStoreID)
        try await addTunes(store, 1...9)
        #expect(try await rows(store).showsCatalogOffer == false)

        try await addTunes(store, 10...10)
        #expect(try await rows(store).showsCatalogOffer)
    }

    @Test func notNowHidesTheCatalogRowForGood() async throws {
        let store = try root.open(CrosstuneStore.deviceStoreID)
        try await addTunes(store, 1...10)

        try await AccountOfferRows.answerCatalogOffer(in: store)
        #expect(try await rows(store).showsCatalogOffer == false)

        try await addTunes(store, 11...30)
        #expect(try await rows(store).showsCatalogOffer == false)
    }

    @Test func reminderAfterFiveMoreRecordingsOnce() async throws {
        let store = try root.open(CrosstuneStore.deviceStoreID)
        try await addRecordings(store, 1...7)
        // No Not now after a purchase yet: never a reminder, however many recordings.
        #expect(try await rows(store).showsRecordingsReminder(isPremium: true) == false)

        try await AfterPurchaseOffer.declined(in: store)
        try await addRecordings(store, 8...11)
        #expect(try await rows(store).showsRecordingsReminder(isPremium: true) == false)

        try await addRecordings(store, 12...12)
        #expect(try await rows(store).showsRecordingsReminder(isPremium: true))
        // Only for a subscriber.
        #expect(try await rows(store).showsRecordingsReminder(isPremium: false) == false)

        try await AccountOfferRows.answerRecordingsReminder(in: store)
        try await addRecordings(store, 13...30)
        #expect(try await rows(store).showsRecordingsReminder(isPremium: true) == false)
    }

    @Test func anAccountsStoreOffersNoRows() throws {
        let store = try root.open("user_a")
        #expect(AccountOfferRows.live(store) == nil)
    }

    @Test func recordingsCountSaysOnlyOnThisDevice() throws {
        var opened: AccountOffer?
        let note = try #require(RecordingsScreen.countNote(isDevice: true, device: .phone) { opened = $0 })
        #expect(note.label == "Only on this iPhone")

        note.action()
        #expect(opened?.title == "Your recordings on every device")
        #expect(opened?.place == .recordingsCount)

        #expect(RecordingsScreen.countNote(isDevice: false, device: .phone) { _ in } == nil)
    }

    /// The approved text names the device held, and lists only the other devices.
    @Test(arguments: [
        (
            DeviceFamily.phone, "Your tunes are only on this iPhone.",
            "Create a free account to open your catalog on your iPad, your Mac, and the web.",
            "Until then, your recordings are only on this iPhone."
        ),
        (
            DeviceFamily.pad, "Your tunes are only on this iPad.",
            "Create a free account to open your catalog on your iPhone, your Mac, and the web.",
            "Until then, your recordings are only on this iPad."
        ),
        (
            DeviceFamily.mac, "Your tunes are only on this Mac.",
            "Create a free account to open your catalog on your iPhone, your iPad, and the web.",
            "Until then, your recordings are only on this Mac."
        ),
    ])
    func settingsWithoutAnAccount(device: DeviceFamily, settings: String, catalog: String, afterPurchase: String) {
        #expect(DeviceAccountSection.onlyOnThisDevice(device) == settings)
        #expect(AccountOffer.catalogBody(for: device) == catalog)
        #expect(AfterPurchaseOffer.untilThen(device) == afterPurchase)
    }
}
