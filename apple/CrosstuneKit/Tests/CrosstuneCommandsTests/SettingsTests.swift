import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import Testing

@testable import CrosstuneCommands

struct SettingsIDTests {
    @Test func isStableForOneUserAndDistinctAcrossUsers() {
        #expect(settingsID(clerkUserID: "user_1") == settingsID(clerkUserID: "user_1"))
        #expect(settingsID(clerkUserID: "user_1") != settingsID(clerkUserID: "user_2"))
    }

    @Test func matchesTheWebClientsDerivationForTheSameUser() {
        // Golden values from the `uuid` npm package's v5 over the same namespace, so both
        // clients converge on one settings row for a given Clerk user id.
        #expect(settingsID(clerkUserID: "user_1") == "a1e77df3-556d-5fd2-a1ca-b5e4928735b5")
        #expect(settingsID(clerkUserID: "user_2") == "809838a4-3b2c-54a3-9adf-a4500d2ad180")
    }
}

@Suite(.timeLimit(.minutes(1))) struct SetInstrumentsTests {
    @Test func writesOneRowAndQueuesIt() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        try await commands.setInstruments(
            clerkUserID: "user_1", instruments: ["violin", "five_string_banjo"], at: noon)

        let id = settingsID(clerkUserID: "user_1")
        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.instruments == ["violin", "five_string_banjo"])
        #expect(row.createdAt == noon)
        #expect(row.updatedAt == noon)
        #expect(row.deletedAt == nil)
        #expect(row.serverSeq == 0)
        let batch = try await store.pendingChanges(limit: 10)
        #expect(batch.count == 1)
        #expect(batch[0].tableName == .userSettings)
        #expect(batch[0].rowID == id)
        #expect(batch[0].op == .upsert)
        #expect(batch[0].data?["instruments"] == .array([.string("violin"), .string("five_string_banjo")]))
        #expect(batch[0].data?["created_at"] == .string(noon.iso))
    }

    @Test func updatesTheSameRowOnASecondCallAndKeepsCreatedAt() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        try await commands.setInstruments(clerkUserID: "user_1", instruments: ["violin"], at: noon)
        try await commands.setInstruments(
            clerkUserID: "user_1", instruments: ["five_string_banjo"], at: later(5 * 60 * 1000))

        let id = settingsID(clerkUserID: "user_1")
        #expect(try await store.read { db in try UserSettings.fetchCount(db) } == 1)
        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.instruments == ["five_string_banjo"])
        #expect(row.createdAt == noon)
        #expect(row.updatedAt == later(5 * 60 * 1000))
    }

    @Test func dedupesARepeatedInstrument() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        try await commands.setInstruments(clerkUserID: "user_1", instruments: ["violin", "violin"], at: noon)

        let id = settingsID(clerkUserID: "user_1")
        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.instruments == ["violin"])
    }
}

@Suite(.timeLimit(.minutes(1))) struct ToggleInstrumentSettingTests {
    @Test func preservesAnInstrumentThisClientDoesNotRecognize() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let id = settingsID(clerkUserID: "user_1")
        try await store.write { writer in
            try writer.put(
                UserSettings(id: id, createdAt: noon, instruments: ["violin", "harmonica"]), at: noon)
        }

        try await commands.toggleInstrumentSetting(clerkUserID: "user_1", instrument: "five_string_banjo", on: true)

        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.instruments == ["violin", "five_string_banjo", "harmonica"])
    }

    @Test func dedupesARepeatedUnrecognizedInstrument() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let id = settingsID(clerkUserID: "user_1")
        try await store.write { writer in
            try writer.put(
                UserSettings(id: id, createdAt: noon, instruments: ["violin", "harmonica", "harmonica"]), at: noon)
        }

        try await commands.toggleInstrumentSetting(clerkUserID: "user_1", instrument: "five_string_banjo", on: true)

        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.instruments == ["violin", "five_string_banjo", "harmonica"])
    }

    @Test func togglesOnFromNoRow() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        try await commands.toggleInstrumentSetting(clerkUserID: "user_1", instrument: "five_string_banjo", on: true)

        let id = settingsID(clerkUserID: "user_1")
        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.instruments == ["five_string_banjo"])
    }

    @Test func togglesTheOnlyInstrumentOff() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let id = settingsID(clerkUserID: "user_1")
        try await store.write { writer in
            try writer.put(UserSettings(id: id, createdAt: noon, instruments: ["violin"]), at: noon)
        }

        try await commands.toggleInstrumentSetting(clerkUserID: "user_1", instrument: "violin", on: false)

        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.instruments == [])
    }

    @Test func appliesBothTogglesWhenTwoAreIssuedWithoutAwaitingTheFirst() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        async let first: Void = commands.toggleInstrumentSetting(
            clerkUserID: "user_1", instrument: "five_string_banjo", on: true)
        async let second: Void = commands.toggleInstrumentSetting(
            clerkUserID: "user_1", instrument: "violin", on: false)
        _ = try await (first, second)

        let id = settingsID(clerkUserID: "user_1")
        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.instruments == ["five_string_banjo"])
    }

    @Test func keepsTheAudioQualityWhenInstrumentsChangeAndSetsItOnItsOwn() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        try await commands.setAudioQuality(clerkUserID: "user_1", quality: "high", at: noon)
        try await commands.toggleInstrumentSetting(
            clerkUserID: "user_1", instrument: "five_string_banjo", on: true, at: later(1))

        let id = settingsID(clerkUserID: "user_1")
        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.audioQuality == "high")
        #expect(row.instruments.contains("five_string_banjo"))
        let entry = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == id })
        #expect(entry.data?["audio_quality"] == .string("high"))
    }
}

@Suite(.timeLimit(.minutes(1))) struct FiveStringBanjoTests {
    @Test func isStoredAndPushedUnderItsOwnName() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        try await commands.setInstruments(clerkUserID: "user_1", instruments: ["five_string_banjo"], at: noon)

        let id = settingsID(clerkUserID: "user_1")
        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.instruments == ["five_string_banjo"])
        let entry = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == id })
        #expect(entry.data?["instruments"] == .array([.string("five_string_banjo")]))
    }
}

@Suite(.timeLimit(.minutes(1))) struct CaptureBitrateTests {
    @Test func followsTheAudioQualitySetting() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        #expect(try await commands.captureBitrate() == 160_000)

        try await commands.setAudioQuality(clerkUserID: store.userID, quality: "high")
        #expect(try await commands.captureBitrate() == 128_000)

        try await commands.setAudioQuality(clerkUserID: store.userID, quality: "low")
        #expect(try await commands.captureBitrate() == 48_000)
    }
}

private let everyService = [
    "apple_music", "tidal", "internet_archive", "slippery_hill", "youtube", "spotify", "bandcamp", "soundcloud",
]

struct SearchableProvidersTests {
    @Test func isEveryProviderButOtherInResultGroupOrder() {
        #expect(searchableProviders == everyService)
        #expect(Set(searchableProviders) == Set(Vocabulary.providers).subtracting(["other"]))
        #expect(searchableProviders.count == Set(searchableProviders).count)
        #expect(UserSettings.defaultSearchProviders == searchableProviders)
    }
}

@Suite(.timeLimit(.minutes(1))) struct ToggleSearchProviderTests {
    private func row(_ store: CrosstuneStore, sourceLocation: SourceLocation = #_sourceLocation) async throws
        -> UserSettings
    {
        let id = settingsID(clerkUserID: "user_1")
        return try #require(
            try await store.read { db in try UserSettings.fetchOne(db, key: id) }, sourceLocation: sourceLocation)
    }

    private func seed(_ store: CrosstuneStore, _ providers: [String]) async throws {
        let id = settingsID(clerkUserID: "user_1")
        try await store.write { writer in
            try writer.put(UserSettings(id: id, createdAt: noon, searchProviders: providers), at: noon)
        }
    }

    @Test func turnsOneOffFromNoRowAndQueuesTheRest() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        try await commands.toggleSearchProvider(clerkUserID: "user_1", provider: "spotify", on: false, at: noon)

        let rest = everyService.filter { $0 != "spotify" }
        #expect(try await row(store).searchProviders == rest)
        let batch = try await store.pendingChanges(limit: 10)
        #expect(batch.count == 1)
        #expect(batch[0].tableName == .userSettings)
        #expect(batch[0].op == .upsert)
        #expect(batch[0].data?["search_providers"] == .array(rest.map(JSONValue.string)))
    }

    @Test func turnsOneOnInCanonicalOrder() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seed(store, ["tidal"])

        try await Commands(store: store).toggleSearchProvider(clerkUserID: "user_1", provider: "youtube", on: true)

        #expect(try await row(store).searchProviders == ["tidal", "youtube"])
    }

    @Test func neverStoresOther() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seed(store, ["tidal"])

        try await Commands(store: store).toggleSearchProvider(clerkUserID: "user_1", provider: "other", on: true)

        #expect(try await row(store).searchProviders == ["tidal"])
    }

    @Test func keepsAServiceThisClientDoesNotRecognizeAfterTheKnownOnes() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seed(store, ["mixcloud", "tidal", "mixcloud"])

        try await Commands(store: store).toggleSearchProvider(clerkUserID: "user_1", provider: "youtube", on: true)

        #expect(try await row(store).searchProviders == ["tidal", "youtube", "mixcloud"])
    }

    @Test func turningTheLastOneOffLeavesNone() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seed(store, ["tidal"])

        try await Commands(store: store).toggleSearchProvider(clerkUserID: "user_1", provider: "tidal", on: false)

        #expect(try await row(store).searchProviders == [])
    }

    @Test func aDeletedRowSearchesEveryService() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seed(store, ["tidal"])
        try await store.write { writer in
            try writer.tombstone(UserSettings.self, id: settingsID(clerkUserID: "user_1"), at: later(1))
        }

        try await Commands(store: store).toggleSearchProvider(
            clerkUserID: "user_1", provider: "youtube", on: false, at: later(2))

        let stored = try await row(store)
        #expect(stored.deletedAt == nil)
        #expect(stored.searchProviders == everyService.filter { $0 != "youtube" })
    }
}

@Suite(.timeLimit(.minutes(1))) struct SettingsWritesKeepOtherFieldsTests {
    @Test func settingInstrumentsKeepsSearchProvidersAndFieldsThisBuildDoesNotModel() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = settingsID(clerkUserID: "user_1")
        try await store.write { writer in
            try writer.put(
                UserSettings(id: id, createdAt: noon, searchProviders: ["tidal"], extra: ["theme": .string("dark")]),
                at: noon)
        }

        try await Commands(store: store).setInstruments(clerkUserID: "user_1", instruments: ["violin"], at: later(1))

        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.instruments == ["violin"])
        #expect(row.searchProviders == ["tidal"])
        #expect(row.extra == ["theme": .string("dark")])
        let entry = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == id })
        #expect(entry.data?["search_providers"] == .array([.string("tidal")]))
        #expect(entry.data?["theme"] == .string("dark"))
    }

    @Test func togglingAServiceKeepsInstrumentsAndAudioQuality() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.setInstruments(clerkUserID: "user_1", instruments: ["guitar"], at: noon)
        try await commands.setAudioQuality(clerkUserID: "user_1", quality: "high", at: later(1))

        try await commands.toggleSearchProvider(clerkUserID: "user_1", provider: "tidal", on: false, at: later(2))

        let id = settingsID(clerkUserID: "user_1")
        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.instruments == ["guitar"])
        #expect(row.audioQuality == "high")
        #expect(row.searchProviders.contains("tidal") == false)
    }

    @Test func everySettingsEditKeepsPlayFirst() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let id = settingsID(clerkUserID: "user_1")
        try await store.write { writer in
            try writer.put(UserSettings(id: id, createdAt: noon, playFirst: UserSettings.playFirstAppleMusic), at: noon)
        }

        try await commands.setInstruments(clerkUserID: "user_1", instruments: ["guitar"], at: later(1))
        try await commands.setAudioQuality(clerkUserID: "user_1", quality: "high", at: later(2))
        try await commands.toggleSearchProvider(clerkUserID: "user_1", provider: "tidal", on: false, at: later(3))

        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.playFirst == UserSettings.playFirstAppleMusic)
        let entry = try #require(try await store.pendingChanges(limit: 10).last)
        #expect(entry.data?["play_first"] == .string(UserSettings.playFirstAppleMusic))
    }

    @Test func aPlayFirstThisBuildDoesNotKnowSurvivesOtherEdits() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = settingsID(clerkUserID: "user_1")
        try await store.write { writer in
            try writer.put(UserSettings(id: id, createdAt: noon, playFirst: "future_choice"), at: noon)
        }

        try await Commands(store: store).setInstruments(clerkUserID: "user_1", instruments: ["guitar"], at: later(1))

        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.playFirst == "future_choice")
        let entry = try #require(try await store.pendingChanges(limit: 10).last)
        #expect(entry.data?["play_first"] == .string("future_choice"))
        #expect(storedPlayFirst(row) == UserSettings.defaultPlayFirst)
    }

    @Test func anAudioQualityThisBuildDoesNotKnowSurvivesOtherEdits() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = settingsID(clerkUserID: "user_1")
        try await store.write { writer in
            try writer.put(UserSettings(id: id, createdAt: noon, audioQuality: "lossless"), at: noon)
        }

        try await Commands(store: store).setInstruments(clerkUserID: "user_1", instruments: ["guitar"], at: later(1))

        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.audioQuality == "lossless")
        let entry = try #require(try await store.pendingChanges(limit: 10).last)
        #expect(entry.data?["audio_quality"] == .string("lossless"))
    }

    @Test func setPlayFirstKeepsTheOtherSettings() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.setInstruments(clerkUserID: "user_1", instruments: ["violin"], at: noon)
        try await commands.setAudioQuality(clerkUserID: "user_1", quality: "high", at: later(1))

        try await commands.setPlayFirst(
            clerkUserID: "user_1", playFirst: UserSettings.playFirstAppleMusic, at: later(2))

        let id = settingsID(clerkUserID: "user_1")
        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.playFirst == UserSettings.playFirstAppleMusic)
        #expect(row.instruments == ["violin"])
        #expect(row.audioQuality == "high")
        #expect(row.updatedAt == later(2))
        let entry = try #require(try await store.pendingChanges(limit: 10).last)
        #expect(entry.data?["play_first"] == .string(UserSettings.playFirstAppleMusic))
    }
}

@Suite(.timeLimit(.minutes(1))) struct NewTuneDefaultsTests {
    @Test func aNewRowStartsWithNoGenreAndWantToLearn() async throws {
        let root = TemporaryRoot()
        let store = try root.open()

        try await Commands(store: store).setInstruments(clerkUserID: "user_1", instruments: ["violin"], at: noon)

        let id = settingsID(clerkUserID: "user_1")
        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.newTuneGenre == nil)
        #expect(row.newTuneStatus == "want_to_learn")
        let entry = try #require(try await store.pendingChanges(limit: 10).last)
        #expect(entry.data?["new_tune_status"] == .string("want_to_learn"))
    }

    @Test func setsAGenreAndAStatusAndKeepsTheOtherSettings() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.setAudioQuality(clerkUserID: "user_1", quality: "high", at: noon)

        try await commands.setNewTuneGenre(clerkUserID: "user_1", genre: "Old-time", at: later(1))
        try await commands.setNewTuneStatus(clerkUserID: "user_1", status: "known", at: later(2))

        let id = settingsID(clerkUserID: "user_1")
        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.audioQuality == "high")
        #expect(row.newTuneGenre == "Old-time")
        #expect(row.newTuneStatus == "known")
        let entry = try #require(try await store.pendingChanges(limit: 10).last)
        #expect(entry.data?["new_tune_genre"] == .string("Old-time"))
        #expect(entry.data?["new_tune_status"] == .string("known"))
    }

    @Test func storesAGenreAsTypedAndABlankOneAsNone() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let id = settingsID(clerkUserID: "user_1")

        try await commands.setNewTuneGenre(clerkUserID: "user_1", genre: "Cape ", at: noon)
        #expect(try await store.read { db in try UserSettings.fetchOne(db, key: id) }?.newTuneGenre == "Cape ")
        try await commands.setNewTuneGenre(clerkUserID: "user_1", genre: "   ", at: later(1))
        #expect(try await store.read { db in try UserSettings.fetchOne(db, key: id) }?.newTuneGenre == nil)
    }

    @Test func everySettingsEditKeepsTheNewTuneDefaults() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = settingsID(clerkUserID: "user_1")
        try await store.write { writer in
            try writer.put(
                UserSettings(id: id, createdAt: noon, newTuneGenre: "Irish", newTuneStatus: "future_status"), at: noon)
        }

        try await Commands(store: store).setInstruments(clerkUserID: "user_1", instruments: ["guitar"], at: later(1))

        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.newTuneGenre == "Irish")
        #expect(row.newTuneStatus == "future_status")
        #expect(storedNewTuneStatus(row) == "want_to_learn")
    }
}

@Suite(.timeLimit(.minutes(1))) struct ReferencePitchTests {
    private func stored(_ store: CrosstuneStore, sourceLocation: SourceLocation = #_sourceLocation) async throws
        -> UserSettings
    {
        let id = settingsID(clerkUserID: "user_1")
        return try #require(
            try await store.read { db in try UserSettings.fetchOne(db, key: id) }, sourceLocation: sourceLocation)
    }

    @Test func setTunerA4HzWritesTheValueAndKeepsEveryOtherField() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.setAudioQuality(clerkUserID: "user_1", quality: "high", at: noon)
        try await commands.setNewTuneGenre(clerkUserID: "user_1", genre: "Old-time", at: later(1))

        try await commands.setTunerA4Hz(clerkUserID: "user_1", hz: 442, at: later(2))

        let row = try await stored(store)
        #expect(row.tunerA4Hz == 442)
        #expect(row.audioQuality == "high")
        #expect(row.newTuneGenre == "Old-time")
        let entry = try #require(try await store.pendingChanges(limit: 10).last)
        #expect(entry.data?["tuner_a4_hz"] == .integer(442))
    }

    @Test func setTunerA4HzClampsToTheRange() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        try await commands.setTunerA4Hz(clerkUserID: "user_1", hz: 500, at: noon)
        #expect(try await stored(store).tunerA4Hz == 450)
        try await commands.setTunerA4Hz(clerkUserID: "user_1", hz: 100, at: later(1))
        #expect(try await stored(store).tunerA4Hz == 430)
    }

    @Test func anotherSettingChangeKeepsTheReferencePitch() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.setTunerA4Hz(clerkUserID: "user_1", hz: 435, at: noon)

        try await commands.setInstruments(clerkUserID: "user_1", instruments: ["violin"], at: later(1))
        try await commands.setAudioQuality(clerkUserID: "user_1", quality: "low", at: later(2))
        try await commands.setNewTuneStatus(clerkUserID: "user_1", status: "known", at: later(3))

        #expect(try await stored(store).tunerA4Hz == 435)
        let entry = try #require(try await store.pendingChanges(limit: 10).last)
        #expect(entry.data?["tuner_a4_hz"] == .integer(435))
    }

    @Test func anOutOfRangeStoredPitchIsPushedAs440WhenAnotherSettingChanges() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = settingsID(clerkUserID: "user_1")
        try await store.write { writer in
            try writer.put(UserSettings(id: id, createdAt: noon, tunerA4Hz: 455), at: noon)
        }

        try await Commands(store: store).setAudioQuality(clerkUserID: "user_1", quality: "low", at: later(1))

        #expect(try await stored(store).tunerA4Hz == 440)
        let entry = try #require(try await store.pendingChanges(limit: 10).last)
        #expect(entry.data?["tuner_a4_hz"] == .integer(440))
    }

    @Test func aDeletedRowResetsThePitchTo440() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = settingsID(clerkUserID: "user_1")
        try await store.write { writer in
            try writer.put(
                UserSettings(id: id, createdAt: noon, deletedAt: noon, tunerA4Hz: 442), at: noon)
        }

        try await Commands(store: store).setAudioQuality(clerkUserID: "user_1", quality: "low", at: later(1))

        #expect(try await stored(store).tunerA4Hz == 440)
    }
}

@Suite(.timeLimit(.minutes(1))) struct AIPermissionTests {
    private static let photos = "ai_photos_allowed"
    private static let text = "ai_text_allowed"

    /// The queued settings change, which holds one entry for the row whatever was written.
    private func queued(_ store: CrosstuneStore) async throws -> JSONObject {
        try #require(try await store.pendingChanges(limit: 10).last?.data)
    }

    /// A row of this account as the server sends it.
    private func wire(photos: Bool, text: Bool, at time: Timestamp, serverSeq: Int64) -> JSONObject {
        [
            "id": .string(settingsID(clerkUserID: "user_1")), "created_at": .string(noon.iso),
            "updated_at": .string(time.iso), "server_seq": .integer(serverSeq), "instruments": .array([]),
            Self.photos: .bool(photos), Self.text: .bool(text),
        ]
    }

    private func pull(_ row: JSONObject, into store: CrosstuneStore) async throws {
        try await store.write { writer in try writer.applyPullPage(rows: [(.userSettings, row)], nextSince: 1) }
    }

    private func answerPush(
        of sent: [OutboxEntry], _ status: PushResult.Status, with row: JSONObject, in store: CrosstuneStore
    ) async throws {
        let id = settingsID(clerkUserID: "user_1")
        try await store.writeDroppingFiles { writer in
            _ = try writer.applyPushResults(
                sent: sent, results: [PushResult(table: .userSettings, id: id, status: status, row: row)],
                at: later(90))
        }
    }

    private func answers(_ store: CrosstuneStore) async throws -> [Bool?] {
        let row = try await store.read { db in
            try UserSettings.fetchOne(db, key: settingsID(clerkUserID: "user_1"))
        }
        return [row?.aiPhotosAllowed, row?.aiTextAllowed]
    }

    /// The waiting change holds an answer that either write changed, and no other one.
    @Test(arguments: [false, true])
    func anAnswerGoesOutWithAnotherSettingInAnyOrder(answerComesFirst: Bool) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await pull(wire(photos: true, text: true, at: noon, serverSeq: 1), into: store)

        if !answerComesFirst {
            try await commands.setAudioQuality(clerkUserID: "user_1", quality: "low", at: later(1))
        }
        try await commands.setAIAllowed(clerkUserID: "user_1", kind: .text, allowed: false, at: later(2))
        if answerComesFirst {
            try await commands.setAudioQuality(clerkUserID: "user_1", quality: "low", at: later(3))
        }

        let data = try await queued(store)
        #expect(data["audio_quality"] == .string("low"))
        #expect(data[Self.text] == .bool(false))
        #expect(data.keys.contains(Self.photos) == false)
    }

    /// The person answers again, so the answer goes out also when this device holds the same one.
    @Test func theSameAnswerGivenAgainGoesOut() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await pull(wire(photos: true, text: true, at: noon, serverSeq: 1), into: store)
        try await Commands(store: store).setAIAllowed(clerkUserID: "user_1", kind: .text, allowed: true, at: later(1))
        #expect(try await queued(store)[Self.text] == .bool(true))
    }

    /// Another device can have turned it off since, and this device does not know that yet.
    @Test func anOlderYesDoesNotGoOutOnceTheNewOneIsTakenBack() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await pull(wire(photos: true, text: true, at: noon, serverSeq: 1), into: store)
        let yes = try await commands.allowAI(clerkUserID: "user_1", kind: .text, at: later(1))
        try await commands.withdrawAIYes(yes, clerkUserID: "user_1", at: later(2))
        #expect(try await queued(store).keys.contains(Self.text) == false)
        #expect(try await answers(store) == [true, true])
    }

    /// A no of another device counts here at once, also when the row waits with a newer change. A yes
    /// that waits from before does not go out: the person gave it without knowing the no.
    @Test(arguments: [false, true])
    func aPulledNoReplacesTheYesHereWhileAnotherChangeWaits(yesWaits: Bool) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await pull(wire(photos: true, text: true, at: noon, serverSeq: 1), into: store)
        try await commands.setAudioQuality(clerkUserID: "user_1", quality: "low", at: later(5))
        if yesWaits {
            try await commands.setAIAllowed(clerkUserID: "user_1", kind: .text, allowed: true, at: later(6))
        }

        try await pull(wire(photos: false, text: false, at: later(2), serverSeq: 2), into: store)

        #expect(try await answers(store) == [false, false])
        let row = try await store.read { db in
            try UserSettings.fetchOne(db, key: settingsID(clerkUserID: "user_1"))
        }
        #expect(row?.audioQuality == "low")
        let data = try await queued(store)
        #expect(data["audio_quality"] == .string("low"))
        #expect(data.keys.contains(Self.text) == false)
    }

    /// The person allowed it on another device, so Settings here no longer says that it is off here.
    @Test func aPulledYesEndsTurnedOffHereWhileAnotherChangeWaits() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await pull(wire(photos: false, text: false, at: noon, serverSeq: 1), into: store)
        try await store.setMeta(.aiReadingTurnedOff, to: true)
        try await Commands(store: store).setAudioQuality(clerkUserID: "user_1", quality: "low", at: later(5))
        try await pull(wire(photos: false, text: true, at: later(2), serverSeq: 2), into: store)
        #expect(try await answers(store) == [false, true])
        #expect(try await store.meta(.aiReadingTurnedOff, as: Bool.self) == false)
    }

    /// The person changes another setting while a push is out. What that push settled does not go out
    /// again with a newer time, and what the server says of the answers holds here.
    @Test(arguments: [PushResult.Status.applied, .stale], [false, true])
    func theAnswerToAPushSettlesTheAnswersAboutAI(status: PushResult.Status, sendsAnswer: Bool) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await pull(wire(photos: true, text: false, at: noon, serverSeq: 1), into: store)
        if sendsAnswer {
            try await commands.setAIAllowed(clerkUserID: "user_1", kind: .text, allowed: true, at: later(1))
        } else {
            try await commands.setAudioQuality(clerkUserID: "user_1", quality: "low", at: later(1))
        }
        let sent = try await store.pendingChanges(limit: 10)
        try await commands.setNewTuneStatus(clerkUserID: "user_1", status: "known", at: later(2))

        let isYesStored = sendsAnswer && status == .applied
        try await answerPush(
            of: sent, status, with: wire(photos: false, text: isYesStored, at: later(1), serverSeq: 2), in: store)

        #expect(try await answers(store) == [false, isYesStored])
        let data = try await queued(store)
        #expect(data["new_tune_status"] == .string("known"))
        #expect(data.keys.contains(Self.photos) == false)
        #expect(data.keys.contains(Self.text) == false)
    }

    @Test func aNoGivenWhileAYesIsSentStays() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.setAIAllowed(clerkUserID: "user_1", kind: .text, allowed: true, at: later(1))
        let sent = try await store.pendingChanges(limit: 10)
        try await commands.setAIAllowed(clerkUserID: "user_1", kind: .text, allowed: false, at: later(2))
        try await answerPush(
            of: sent, .applied, with: wire(photos: false, text: true, at: later(1), serverSeq: 1), in: store)
        #expect(try await answers(store)[1] == false)
        #expect(try await queued(store)[Self.text] == .bool(false))
    }

    /// The server takes every no as an answer of the person, also from a push that is out of date.
    @Test func theFirstSettingsRowHoldsNoAnswerThatNobodyGave() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await Commands(store: store).setInstruments(clerkUserID: "user_1", instruments: ["violin"], at: later(1))
        let data = try await queued(store)
        #expect(data["instruments"] == .array([.string("violin")]))
        #expect(data.keys.contains(Self.photos) == false)
        #expect(data.keys.contains(Self.text) == false)
    }

    /// The answer of this device can be older than one that another device gave since.
    @Test(arguments: [nil, true, false] as [Bool?])
    func aChangeOfAnotherSettingSendsNoAnswer(photosAnswer: Bool?) async throws {
        let textAnswer = photosAnswer.map { !$0 }
        let root = TemporaryRoot()
        let store = try root.open()
        let id = settingsID(clerkUserID: "user_1")
        var wire: JSONObject = [
            "id": .string(id), "created_at": .string(noon.iso), "updated_at": .string(noon.iso),
            "server_seq": .integer(1), "instruments": .array([]),
        ]
        wire[Self.photos] = photosAnswer.map(JSONValue.bool)
        wire[Self.text] = textAnswer.map(JSONValue.bool)
        try await store.write { [wire] writer in
            try writer.applyPullPage(rows: [(.userSettings, wire)], nextSince: 1)
        }

        try await Commands(store: store).setAudioQuality(clerkUserID: "user_1", quality: "low", at: later(1))

        let data = try await queued(store)
        #expect(data["audio_quality"] == .string("low"))
        // Absent, not null: the server refuses null, and keeps its own answer for a missing key
        #expect(data.keys.contains(Self.photos) == false)
        #expect(data.keys.contains(Self.text) == false)
        // A field this build misnames would still be pushed from `extra`, so the row is read too
        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.aiPhotosAllowed == photosAnswer)
        #expect(row.aiTextAllowed == textAnswer)
    }

    @Test(arguments: [(AIReadKind.photos, photos, text), (.text, text, photos)])
    func anAnswerForOneKindSaysNothingAboutTheOther(kind: AIReadKind, key: String, otherKey: String) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        for (allowed, start) in [(true, 0), (false, 2)] as [(Bool, Int64)] {
            try await commands.setAIAllowed(clerkUserID: "user_1", kind: kind, allowed: allowed, at: later(start))
            // An edit of another setting keeps the answer
            try await commands.setInstruments(clerkUserID: "user_1", instruments: ["violin"], at: later(start + 1))

            let data = try await queued(store)
            #expect(data[key] == .bool(allowed))
            #expect(data.keys.contains(otherKey) == false)
        }
    }

    /// The server keeps its own answer for a missing key, so a yes that it can have must be followed by a no.
    @Test(arguments: [nil, false, true] as [Bool?], [false, true])
    func aWithdrawnYesIsNeverLeftToSync(earlier: Bool?, isSent: Bool) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        if let earlier {
            try await store.write { writer in
                try writer.setAIAllowed(clerkUserID: "user_1", allowed: earlier, at: later(0))
            }
        }

        let yes = try await commands.allowAI(clerkUserID: "user_1", kind: .text, at: later(1))
        let sent = try await store.pendingChanges(limit: 10)
        #expect(sent.last?.data?[Self.text] == .bool(true))
        try await commands.withdrawAIYes(yes, clerkUserID: "user_1", at: later(2))
        if isSent {
            // The server's answer to the yes comes after it was taken back.
            let id = settingsID(clerkUserID: "user_1")
            var stored = try #require(sent.last?.data)
            stored["id"] = .string(id)
            stored["updated_at"] = .string(later(1).iso)
            stored["server_seq"] = .integer(1)
            try await store.writeDroppingFiles { [stored] writer in
                _ = try writer.applyPushResults(
                    sent: sent, results: [PushResult(table: .userSettings, id: id, status: .applied, row: stored)],
                    at: later(3))
            }
        }

        let isAllowed = earlier == true
        let row = try await store.read { db in
            try UserSettings.fetchOne(db, key: settingsID(clerkUserID: "user_1"))
        }
        #expect(storedAIAllowed(row, kind: .text) == isAllowed)
        // An older yes is what was sent already.
        if !(isAllowed && isSent) { #expect(try await queued(store)[Self.text] == .bool(isAllowed)) }
        #expect((try await store.meta(.aiReadingTurnedOff, as: Bool.self) ?? false) == (earlier == false))
    }

    /// Another device can say no before the yes or right after it. An older yes than that never comes back.
    @Test(arguments: [false, true])
    func takingBackAYesKeepsTheNoOfAnotherDevice(comesAfterTheYes: Bool) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let id = settingsID(clerkUserID: "user_1")
        try await commands.setAIAllowed(clerkUserID: "user_1", kind: .text, allowed: true, at: later(0))
        func turnOffElsewhere() async throws {
            let sent = try await store.pendingChanges(limit: 10)
            var row = try #require(sent.last?.data)
            row["id"] = .string(id)
            row["updated_at"] = .string(later(5).iso)
            row["server_seq"] = .integer(1)
            row[Self.text] = .bool(false)
            try await store.writeDroppingFiles { [row] writer in
                _ = try writer.applyPushResults(
                    sent: sent, results: [PushResult(table: .userSettings, id: id, status: .applied, row: row)],
                    at: later(5))
            }
        }

        if !comesAfterTheYes { try await turnOffElsewhere() }
        let yes = try await commands.allowAI(clerkUserID: "user_1", kind: .text, at: later(6))
        if comesAfterTheYes { try await turnOffElsewhere() }
        try await commands.withdrawAIYes(yes, clerkUserID: "user_1", at: later(7))
        let row = try await store.read { db in try UserSettings.fetchOne(db, key: id) }
        #expect(row?.aiTextAllowed == false)
    }

    enum Answer: Sendable {
        /// The switch in Settings on this device.
        case switchedTo(Bool)
        /// An answer to the question before a send.
        case answered(AIReadKind, Bool)
        /// The row of another device.
        case pulled(Bool)
    }

    /// Only the switch of this device can turn it off, and any yes ends that. The synced answer alone
    /// cannot tell a no from a person who was never asked.
    @Test(
        arguments: [
            ([], nil), ([.pulled(false)], nil), ([.answered(.text, false)], nil), ([.switchedTo(false)], true),
            ([.switchedTo(false), .switchedTo(true)], false), ([.switchedTo(false), .answered(.text, true)], false),
            ([.switchedTo(false), .answered(.photos, true)], false),
            // The no still waits for a push, so it is newer to the account than the pulled yes.
            ([.switchedTo(false), .pulled(true)], true),
            ([.switchedTo(false), .pulled(false), .pulled(true)], false),
            ([.switchedTo(false), .pulled(false)], true), ([.pulled(true), .switchedTo(false)], true),
        ] as [([Answer], Bool?)])
    func whetherItWasTurnedOffOnThisDevice(answers: [Answer], isTurnedOff: Bool?) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = settingsID(clerkUserID: "user_1")
        for (step, answer) in answers.enumerated() {
            let time = later(Int64(step))
            try await store.write { writer in
                switch answer {
                case .switchedTo(let isOn): try writer.setAIAllowed(clerkUserID: "user_1", allowed: isOn, at: time)
                case .answered(let kind, let allowed):
                    try writer.setAIAllowed(clerkUserID: "user_1", kind: kind, allowed: allowed, at: time)
                case .pulled(let allowed):
                    let row: JSONObject = [
                        "id": .string(id), "created_at": .string(noon.iso), "updated_at": .string(time.iso),
                        "server_seq": .integer(Int64(step + 1)), "instruments": .array([]),
                        Self.photos: .bool(allowed), Self.text: .bool(allowed),
                    ]
                    try writer.applyPullPage(rows: [(.userSettings, row)], nextSince: Int64(step + 1))
                }
            }
        }
        #expect(try await store.meta(.aiReadingTurnedOff, as: Bool.self) == isTurnedOff)
    }
}
