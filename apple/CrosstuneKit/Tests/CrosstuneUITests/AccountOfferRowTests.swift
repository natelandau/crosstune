import CrosstuneAnalytics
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
        #expect(try await rows(store).showsCatalogOffer(query: "") == false)

        try await addTunes(store, 10...10)
        #expect(try await rows(store).showsCatalogOffer(query: ""))
        // Never over the results of a search.
        #expect(try await rows(store).showsCatalogOffer(query: "reel") == false)
    }

    @Test func notNowHidesTheCatalogRowForGood() async throws {
        let store = try root.open(CrosstuneStore.deviceStoreID)
        try await addTunes(store, 1...10)

        try await store.setMeta(.catalogOfferAnswered, to: true)
        #expect(try await rows(store).showsCatalogOffer(query: "") == false)

        try await addTunes(store, 11...30)
        #expect(try await rows(store).showsCatalogOffer(query: "") == false)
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

        try await store.setMeta(.recordingsReminderAnswered, to: true)
        try await addRecordings(store, 13...30)
        #expect(try await rows(store).showsRecordingsReminder(isPremium: true) == false)
    }

    @Test func anAccountsStoreOffersNoRows() throws {
        let store = try root.open("user_a")
        #expect(AccountOfferRows.live(store) == nil)
    }

    @Test func recordingsOnDeviceNoteOpensTheOffer() throws {
        var opened: AccountOffer?
        let note = try #require(RecordingsScreen.countNote(isDevice: true, device: .phone) { opened = $0 })
        note.action()
        #expect(opened?.title == AccountOffer.recordingsTitle)
        #expect(opened?.place == .recordingsOnDevice)

        #expect(RecordingsScreen.countNote(isDevice: false, device: .phone) { _ in } == nil)
    }

    /// Text about what is kept names the device held, and the catalog offer only the other ones.
    @Test(arguments: [DeviceFamily.phone, .pad, .mac])
    func offerTextNamesTheDevice(device: DeviceFamily) {
        #expect(DeviceAccountSection.onlyOnThisDevice(device).contains(device.name))
        #expect(AfterPurchaseOffer.untilThen(device).contains(device.name))
        let catalog = AccountOffer.catalogBody(for: device)
        for family in [DeviceFamily.phone, .pad, .mac] {
            #expect(catalog.contains(family.name) == (family != device))
        }
    }

    /// With no account, Settings holds the ways to an account and the plan.
    @Test func settingsWithoutAnAccount() {
        #expect(
            Set(SettingsRoot.groups(isDevice: true, hasStore: true)) == [.deviceAccount, .plan, .stats, .pages])
        #expect(Set(SettingsRoot.groups(isDevice: false, hasStore: true)) == [.accountCard, .stats, .pages])
        #if os(macOS)
            #expect(MacSettingsTabs.Pane.account.sections.isSuperset(of: [.plan, .account]))
        #endif
    }

    /// The offer counts as shown once per place on the device, however often it draws.
    @Test func reportsEachPlaceShownOncePerDevice() async throws {
        let store = try root.open(CrosstuneStore.deviceStoreID)
        let sink = RecordingAnalyticsSink()
        for _ in 1...2 {
            await AccountOfferModel(place: .catalog, analytics: sink.client, store: store).shown()
        }
        await AccountOfferModel(place: .settings, analytics: sink.client, store: store).shown()

        #expect(
            sink.captures == [
                .init(name: "account_offer_shown", properties: ["place": .string("catalog")]),
                .init(name: "account_offer_shown", properties: ["place": .string("settings")]),
            ])
    }
}
