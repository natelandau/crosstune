import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneAuth
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

/// A setting reports its new value once the musician's change is stored, and nothing for a change
/// that arrives from another device or a write that is refused.
@MainActor
@Suite struct SettingsEventTests {
    private let root = TemporaryRoot()
    private let sink = RecordingAnalyticsSink()

    private func loaded(_ store: CrosstuneStore, sourceLocation: SourceLocation = #_sourceLocation) async throws
        -> SettingsModel
    {
        let model = SettingsModel(store: store, engine: nil, analytics: sink.client)
        try await eventually(sourceLocation: sourceLocation) { model.isLoaded }
        return model
    }

    private func changed(_ name: String, _ value: AnalyticsValue) -> RecordingAnalyticsSink.Capture {
        .init(
            name: "setting_changed", properties: ["setting": .string(name), "value": value],
            set: ["setting_\(name)": value])
    }

    @Test func choosingTheQualityAlreadyChosenReportsNothing() async throws {
        let store = try root.open()
        let model = try await loaded(store)

        model.setAudioQuality(UserSettings.defaultAudioQuality)
        model.setPlayFirst(model.playFirst)
        model.setKeepsOffline(false)
        model.setAudioQuality("low")

        try await eventually { sink.captures.count == 1 }
        #expect(sink.captures == [changed("audio_quality", .string("low"))])
    }

    @Test func reportsPlayFirstDownloadAllAndTheInstrumentsPlayed() async throws {
        let store = try root.open()
        let model = try await loaded(store)

        model.setPlayFirst("apple_music")
        model.setKeepsOffline(true)
        model.setPlays("mandolin", true)
        model.setPlays("violin", true)

        try await eventually { sink.captures.count == 4 }
        #expect(
            sink.captures == [
                changed("play_first", .string("apple_music")), changed("download_all", .bool(true)),
                changed("instruments", .strings(["mandolin"])),
                changed("instruments", .strings(["violin", "mandolin"])),
            ])
    }

    @Test func reportsWhetherAIMayReadListsOnceForEachChange() async throws {
        let store = try root.open()
        let model = try await loaded(store)

        for isOn in [false, true, true, false] { model.setReadsListsWithAI(isOn) }
        model.setAudioQuality("low")

        try await eventually { sink.captures.last == changed("audio_quality", .string("low")) }
        #expect(
            sink.captures.dropLast() == [
                changed("read_lists_with_ai", .bool(true)), changed("read_lists_with_ai", .bool(false)),
            ])
    }

    /// The audio quality change queued last settles last, so the captures before it are final.
    @Test func reportsANewTuneStatusOnceAndNotWhenPickedAgain() async throws {
        let store = try root.open()
        let model = try await loaded(store)

        model.setNewTuneStatus(model.newTuneStatus)
        model.setNewTuneStatus("learning")
        model.setNewTuneStatus("learning")
        model.setAudioQuality("low")

        try await eventually { sink.captures.count == 2 }
        #expect(
            sink.captures == [
                changed("new_tune_status", .string("learning")), changed("audio_quality", .string("low")),
            ])
    }

    @Test func settingTheReferencePitchSendsSettingChanged() async throws {
        let store = try root.open()
        let model = try await loaded(store)
        #expect(model.tunerA4Hz == 440)

        model.setTunerA4Hz(440)
        model.setTunerA4Hz(442)
        model.setTunerA4Hz(442)

        try await eventually { model.tunerA4Hz == 442 && sink.captures.count == 1 }
        #expect(sink.captures == [changed("tuner_a4_hz", .int(442))])
    }

    @Test func reportsAGenreBeingSetOnceHoweverManyKeysAreTyped() async throws {
        let store = try root.open()
        let model = try await loaded(store)

        for typed in ["R", "Re", "Reel", "Reels", "Reels "] { model.setNewTuneGenre(typed) }
        model.setAudioQuality("low")

        try await eventually { sink.captures.count == 2 }
        #expect(
            sink.captures == [
                changed("new_tune_genre_set", .bool(true)), changed("audio_quality", .string("low")),
            ])
    }

    @Test func reportsAClearedGenreOnce() async throws {
        let store = try root.open()
        let model = try await loaded(store)

        for typed in ["Reel", "Ree", "", " "] { model.setNewTuneGenre(typed) }
        model.setAudioQuality("low")

        try await eventually { sink.captures.count == 3 }
        #expect(
            sink.captures == [
                changed("new_tune_genre_set", .bool(true)), changed("new_tune_genre_set", .bool(false)),
                changed("audio_quality", .string("low")),
            ])
    }

    @Test func reportsAGenreSetByALaterKeystrokeWhenTheFirstOneFails() async throws {
        let store = try root.open()
        let model = try await loaded(store)
        try await store.write { writer in
            for event in ["INSERT", "UPDATE"] {
                try writer.db.execute(
                    sql: """
                        CREATE TRIGGER refuse_genre_\(event.lowercased()) BEFORE \(event) ON user_settings
                        WHEN NEW.new_tune_genre = 'R' BEGIN SELECT RAISE(ABORT, 'refused'); END
                        """)
            }
        }

        model.setNewTuneGenre("R")
        model.setNewTuneGenre("Re")
        model.setAudioQuality("low")

        try await eventually { sink.captures.count == 2 }
        #expect(
            sink.captures == [
                changed("new_tune_genre_set", .bool(true)), changed("audio_quality", .string("low")),
            ])
    }

    @Test func reportsTheServicesSearchedAfterAToggle() async throws {
        let store = try root.open()
        try await Commands(store: store).toggleSearchProvider(clerkUserID: store.userID, provider: "tidal", on: false)
        let model = try await loaded(store)

        model.setSearches("youtube", false)

        try await eventually { sink.captures.count == 1 }
        let services = try #require(sink.captures.first?.properties["value"])
        guard case .strings(let names) = services else {
            Issue.record("The value is not a list of services")
            return
        }
        #expect(names.contains("youtube") == false)
        #expect(names.contains("tidal") == false)
        #expect(names.contains("spotify"))
        #expect(sink.captures.first?.set["setting_search_providers"] == services)
    }

    /// The Mac's Tunes tab shows the toggles the sheets hold, through the same bindings, so a
    /// toggle reports the same event wherever it shows.
    @Test func theTogglesReportTheSameEventsWhereverTheyShow() async throws {
        let store = try root.open()
        let model = try await loaded(store)

        InstrumentsChoices.binding("mandolin", model: model).wrappedValue = true
        try await eventually { sink.captures.count == 1 }
        #expect(sink.captures == [changed("instruments", .strings(["mandolin"]))])

        MusicServicesChoices.binding("youtube", model: model).wrappedValue = false
        try await eventually { sink.captures.count == 2 }
        #expect(sink.captures.last?.name == "setting_changed")
        #expect(sink.captures.last?.properties["setting"] == .string("search_providers"))
        #expect(InstrumentsChoices.binding("mandolin", model: model).wrappedValue)
        #expect(MusicServicesChoices.binding("youtube", model: model).wrappedValue == false)
    }

    @Test func aChangeFromAnotherDeviceReportsNothing() async throws {
        let store = try root.open()
        let model = try await loaded(store)

        try await Commands(store: store).setAudioQuality(clerkUserID: store.userID, quality: "highest")
        try await store.setMeta(.keepOffline, to: true)

        try await eventually { model.audioQuality == "highest" && model.keepsOffline }
        #expect(sink.calls.isEmpty)
    }

    @Test func aRefusedChoiceReportsNothing() async throws {
        let store = try root.open()
        let model = try await loaded(store)

        try store.close()
        model.setAudioQuality("high")

        try await eventually { model.qualityFailure != nil }
        #expect(sink.calls.isEmpty)
    }

    @Test func aRefusedNewTuneChoiceReportsNothing() async throws {
        let store = try root.open()
        let model = try await loaded(store)

        try store.close()
        model.setNewTuneStatus("known")
        model.setNewTuneGenre("Reel")

        try await eventually { model.newTuneStatusFailure != nil && model.newTuneGenreFailure != nil }
        #expect(sink.calls.isEmpty)
    }

    @Test func appearanceAndChannelsReportUnderTheirOwnNames() {
        for appearance in Appearance.allCases {
            #expect(AppearanceChoice(appearance).rawValue == appearance.rawValue)
        }
        for channels in CaptureChannels.allCases {
            #expect(ChannelChoice(channels).rawValue == channels.rawValue)
        }
    }

    @Test func theAppLockReportsItsDelayOnlyWhileItIsOn() {
        for delay in AppLockDelay.allCases {
            #expect(AppLockChoice(isOn: false, delay: delay) == .off)
        }
        #expect(
            AppLockDelay.allCases.map { AppLockChoice(isOn: true, delay: $0) } == [
                .immediately, .fifteenMinutes, .thirtyMinutes, .oneHour,
            ])
    }

    @Test func deviceSettingsReadWhatTheDeviceHolds() throws {
        let suite = TemporaryDefaults("DeviceSettingsTests")
        #expect(
            DeviceSettings.current(defaults: suite.defaults) == [
                .appearance(.system), .textSize(0), .captureChannels(.stereo),
            ])

        suite.defaults.set("dark", forKey: Appearance.storageKey)
        suite.defaults.set(2, forKey: TextSize.storageKey)
        suite.defaults.set("mono", forKey: CaptureChannels.storageKey)

        #expect(
            DeviceSettings.current(defaults: suite.defaults) == [
                .appearance(.dark), .textSize(2), .captureChannels(.mono),
            ])
    }
}
