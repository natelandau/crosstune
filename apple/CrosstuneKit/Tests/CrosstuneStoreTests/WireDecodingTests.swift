import Foundation
import Testing

@testable import CrosstuneStore

private func wire(_ json: String) throws -> JSONObject {
    try JSONDecoder().decode(JSONObject.self, from: Data(json.utf8))
}

@Test func aWireRowDropsOwnershipAndKeepsWhatThisBuildDoesNotKnow() throws {
    let tune = try Tune(
        wire: wire(
            #"""
            {
              "id": "0b7c9a52-3f0e-4d6a-9d1e-6f4a2b8c1e01",
              "created_at": "2026-09-20T18:04:11Z",
              "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null,
              "server_seq": 41,
              "owner_user_id": "3e5b1b3a-1111-4444-8888-000000000000",
              "title": "Cluck Old Hen",
              "modes": ["lydian"],
              "tempo": 120
            }
            """#))

    #expect(tune.id == "0b7c9a52-3f0e-4d6a-9d1e-6f4a2b8c1e01")
    #expect(tune.modes == ["lydian"])
    #expect(tune.extra == ["tempo": .integer(120)])
}

@Test func aWireRowFillsAnOmittedFieldWithTheContractsDefault() throws {
    let tune = try Tune(
        wire: wire(
            #"""
            {
              "id": "0b7c9a52-3f0e-4d6a-9d1e-6f4a2b8c1e01",
              "created_at": "2026-09-20T18:04:11Z",
              "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null,
              "server_seq": 41,
              "owner_user_id": null,
              "title": "Cluck Old Hen",
              "modes": []
            }
            """#))

    #expect(tune.alternateTitles == [])
    #expect(tune.isCrooked == false)
    #expect(tune.tunings == [:])
    #expect(tune.extra == [:])
}

@Test func aWireSettingsRowWithoutSearchProvidersSearchesEveryService() throws {
    let settings = try UserSettings(
        wire: wire(
            #"""
            {
              "id": "settings-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 7, "user_id": "owner-1", "instruments": []
            }
            """#))

    #expect(
        settings.searchProviders == [
            "apple_music", "tidal", "internet_archive", "slippery_hill", "youtube", "spotify", "bandcamp", "soundcloud",
        ])
    #expect(settings.extra == [:])
}

@Test func aWireSettingsRowWithoutPlayFirstPlaysRecordingsFirst() throws {
    let settings = try UserSettings(
        wire: wire(
            #"""
            {
              "id": "settings-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 7, "user_id": "owner-1", "instruments": []
            }
            """#))

    #expect(settings.playFirst == "recordings")
    #expect(settings.extra == [:])
}

@Test func aWireRecordingWithoutOriginIsOwn() throws {
    let recording = try Recording(
        wire: wire(
            #"""
            {
              "id": "recording-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 6, "user_id": "owner-1",
              "tune_id": "tune-1", "source": "microphone", "added_at": "2026-09-20T18:04:11Z",
              "recorded_at": "2026-09-20T18:04:11Z", "recorded_precision": "time",
              "position": 0, "state": "ready"
            }
            """#))

    #expect(recording.origin == "own")
    #expect(recording.originURL == nil)
    #expect(recording.extra == [:])
}

@Test func aWireRecordingWithNoRecordedDateKeepsWhenItWasAdded() throws {
    let recording = try Recording(
        wire: wire(
            #"""
            {
              "id": "recording-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 6, "user_id": "owner-1",
              "tune_id": null, "source": "upload", "added_at": "2026-09-20T18:04:11Z",
              "recorded_at": null, "recorded_precision": null, "position": 0, "state": "ready"
            }
            """#))

    #expect(recording.addedAt == Timestamp(iso: "2026-09-20T18:04:11Z"))
    #expect(recording.recordedAt == nil)
    #expect(recording.recordedPrecision == nil)
    #expect(recording.precision == nil)
    #expect(recording.extra == [:])
}

@Test func aWireRecordingDecodesEveryPrecision() throws {
    for (precision, at) in [
        ("year", "1937-01-01T00:00:00Z"), ("month", "1998-05-01T00:00:00Z"),
        ("day", "1998-10-03T00:00:00Z"), ("time", "2026-10-03T16:12:00.250Z"),
    ] {
        let recording = try Recording(
            wire: wire(
                #"""
                {
                  "id": "recording-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
                  "deleted_at": null, "server_seq": 6, "user_id": "owner-1",
                  "tune_id": null, "source": "microphone", "added_at": "2026-09-20T18:04:11Z",
                  "recorded_at": "\#(at)", "recorded_precision": "\#(precision)", "position": 0, "state": "ready"
                }
                """#))
        #expect(recording.recordedAt == Timestamp(iso: at))
        #expect(recording.recordedPrecision == precision)
        #expect(recording.precision?.rawValue == precision)
        #expect(recording.extra == [:])
    }
}

@Test func aWireRecordingKeepsAPrecisionThisBuildDoesNotKnow() throws {
    let recording = try Recording(
        wire: wire(
            #"""
            {
              "id": "recording-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 6, "user_id": "owner-1",
              "tune_id": null, "source": "microphone", "added_at": "2026-09-20T18:04:11Z",
              "recorded_at": "1930-01-01T00:00:00Z", "recorded_precision": "decade", "position": 0, "state": "ready"
            }
            """#))

    #expect(recording.recordedPrecision == "decade")
    #expect(recording.precision == nil)
}

@Test func aWireRowDecodesAFullRowForEveryTable() throws {
    let tune = try Tune(
        wire: wire(
            #"""
            {
              "id": "tune-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 1, "owner_user_id": "owner-1",
              "title": "Grey Eagle", "alternate_titles": ["Gray Eagle"], "composer": "Traditional",
              "genre": "Old-Time", "tune_type": "reel", "key": "D", "modes": ["major", "mixolydian"],
              "time_signature": "2/4", "part_structure": "AABB", "is_crooked": true,
              "lyrics": "la la la", "tunings": {"violin": "AEAE"}
            }
            """#))
    #expect(tune.title == "Grey Eagle")
    #expect(tune.tunings == ["violin": .string("AEAE")])

    let userTune = try UserTune(
        wire: wire(
            #"""
            {
              "id": "user-tune-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 2, "user_id": "owner-1",
              "tune_id": "tune-1", "status": "learning", "learned_from": "a session",
              "learned_on": "2026-01-01", "notes": "sounds good", "archived_at": null,
              "play_recording_id": "rec-1", "play_link_id": null
            }
            """#))
    #expect(userTune.status == "learning")
    #expect(userTune.learnedOn == "2026-01-01")
    #expect(userTune.playRecordingID == "rec-1")
    #expect(userTune.playLinkID == nil)
    #expect(userTune.extra == [:])

    let list = try TuneList(
        wire: wire(
            #"""
            {
              "id": "list-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 3, "user_id": "owner-1",
              "name": "Thursday jam", "position": 3
            }
            """#))
    #expect(list.name == "Thursday jam")
    #expect(list.position == 3)

    let item = try ListItem(
        wire: wire(
            #"""
            {
              "id": "item-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 4,
              "list_id": "list-1", "user_tune_id": "user-tune-1", "position": 1
            }
            """#))
    #expect(item.listID == "list-1")
    #expect(item.userTuneID == "user-tune-1")

    let link = try RecordingLink(
        wire: wire(
            #"""
            {
              "id": "link-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 5, "added_by_user_id": "owner-1",
              "tune_id": "tune-1", "url": "https://example.com", "provider": "youtube",
              "provider_ref": "abc123", "title": "A Recording", "artwork_url": "a",
              "key": "A", "mode": "major", "tunings": {"violin": {"tuning": "AEAE"}}, "position": 2
            }
            """#))
    #expect(link.url == "https://example.com")
    #expect(link.artworkURL == "a")
    #expect(link.key == "A" && link.mode == "major")
    #expect(link.tunings == ["violin": .object(["tuning": .string("AEAE")])])

    let loop = try RecordingLoop(
        wire: wire(
            #"""
            {
              "id": "loop-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 7, "user_id": "owner-1",
              "recording_id": "recording-1", "label": null, "start_ms": 1500, "end_ms": 9000, "color": 3
            }
            """#))
    #expect(loop.recordingID == "recording-1")
    #expect(loop.label == nil)
    #expect(loop.startMs == 1500)
    #expect(loop.endMs == 9000)
    #expect(loop.color == 3)

    let recording = try Recording(
        wire: wire(
            #"""
            {
              "id": "recording-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 6, "user_id": "owner-1",
              "tune_id": "tune-1", "source": "import", "added_at": "2026-09-20T18:04:11Z",
              "label": "Recording 1", "position": 0, "state": "ready", "duration_ms": 5000,
              "playback_mime": "audio/mp4", "playback_bytes": 2048, "error": null,
              "origin": "slippery_hill", "origin_url": "https://www.slippery-hill.com/recordings/1"
            }
            """#))
    #expect(recording.source == "import")
    #expect(recording.origin == "slippery_hill")
    // A server that predates tunings sends none.
    #expect(recording.tunings == [:])
    #expect(recording.originURL == "https://www.slippery-hill.com/recordings/1")
    #expect(recording.durationMs == 5000)

    let settings = try UserSettings(
        wire: wire(
            #"""
            {
              "id": "settings-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 7, "user_id": "owner-1",
              "audio_quality": "high", "instruments": ["violin", "banjo"], "search_providers": ["tidal"],
              "play_first": "apple_music"
            }
            """#))
    #expect(settings.audioQuality == "high")
    #expect(settings.instruments == ["violin", "banjo"])
    #expect(settings.searchProviders == ["tidal"])
    #expect(settings.playFirst == "apple_music")

    for record in [
        tune.extra, userTune.extra, list.extra, item.extra, link.extra, recording.extra, loop.extra, settings.extra,
    ] {
        #expect(record == [:])
    }
}

@Test func aWireEntitlementsRowDropsOwnershipAndKeepsWhatThisBuildDoesNotKnow() throws {
    let row = try Entitlement(
        wire: wire(
            #"""
            {
              "id": "entitlement-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40.123456Z",
              "deleted_at": null, "server_seq": 9, "user_id": "owner-1",
              "premium_source": "apple", "premium_expires_at": "2026-10-20T18:04:11.5Z", "auto_renews": true,
              "trial_starts_at": "2026-09-01T00:00:00Z", "trial_ends_at": "2026-10-01T00:00:00Z",
              "premium_quota_bytes": 53687091200,
              "recording_notice_seen_at": "2026-09-22T10:00:00Z",
              "trial_reminder_seen_at": null, "trial_end_seen_at": null, "storage_addon": true
            }
            """#))
    #expect(row.id == "entitlement-1")
    #expect(row.updatedAt == Timestamp(iso: "2026-09-21T02:15:40.123Z"))
    #expect(row.premiumSource == "apple")
    #expect(row.premiumExpiresAt == Timestamp(iso: "2026-10-20T18:04:11.500Z"))
    #expect(row.autoRenews)
    #expect(row.trialStartsAt == Timestamp(iso: "2026-09-01T00:00:00.000Z"))
    #expect(row.trialEndsAt == Timestamp(iso: "2026-10-01T00:00:00.000Z"))
    #expect(row.premiumQuotaBytes == 53_687_091_200)
    // A server without the free limits sends neither.
    #expect(row.freeRecordingLimit == 5)
    #expect(row.freeQuotaBytes == 100_000_000)
    #expect(row.recordingNoticeSeenAt == Timestamp(iso: "2026-09-22T10:00:00.000Z"))
    #expect(row.trialReminderSeenAt == nil)
    #expect(row.trialEndSeenAt == nil)
    #expect(row.extra == ["storage_addon": .bool(true)])
    #expect(Entitlement.table == .entitlements)
    #expect(SyncTable.entitlements.isEvent == false)
}

@Test func aWireRowReadsItsNameListsAndRecordingSourceAndKey() throws {
    let recording = try Recording(
        wire: wire(
            #"""
            {
              "id": "recording-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 6, "user_id": "owner-1",
              "tune_id": null, "source": "import", "added_at": "2026-09-20T18:04:11Z", "position": 0,
              "state": "ready", "players": "Ann, Bo", "player_names": ["Ann", "Bo"],
              "source_name": "Slippery-Hill", "source_url": "https://www.slippery-hill.com/recordings/1", "key": "D",
              "mode": "major"
            }
            """#))
    #expect(recording.playerNames == ["Ann", "Bo"])
    #expect(recording.sourceName == "Slippery-Hill")
    #expect(recording.sourceURL == "https://www.slippery-hill.com/recordings/1")
    #expect(recording.key == "D")
    #expect(recording.mode == "major")
    #expect(recording.extra == [:])

    let tune = try Tune(
        wire: wire(
            #"""
            {
              "id": "tune-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 1, "title": "Grey Eagle", "modes": [],
              "composer": "Ed Haley", "composer_names": ["Ed Haley"]
            }
            """#))
    #expect(tune.composerNames == ["Ed Haley"])

    let userTune = try UserTune(
        wire: wire(
            #"""
            {
              "id": "user-tune-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 2, "tune_id": "tune-1", "status": "learning",
              "learned_from": "Kevin", "learned_from_names": ["Kevin"]
            }
            """#))
    #expect(userTune.learnedFromNames == ["Kevin"])
}

@Test func aWireRowWithoutNameListsReadsThemAsEmpty() throws {
    let recording = try Recording(
        wire: wire(
            #"""
            {
              "id": "recording-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 6, "tune_id": null, "source": "microphone",
              "added_at": "2026-09-20T18:04:11Z", "position": 0, "state": "ready"
            }
            """#))
    let tune = try Tune(
        wire: wire(
            #"""
            {
              "id": "tune-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 1, "title": "Grey Eagle", "modes": []
            }
            """#))
    let userTune = try UserTune(
        wire: wire(
            #"""
            {
              "id": "user-tune-1", "created_at": "2026-09-20T18:04:11Z", "updated_at": "2026-09-21T02:15:40Z",
              "deleted_at": null, "server_seq": 2, "tune_id": "tune-1", "status": "learning"
            }
            """#))
    #expect(recording.playerNames == [])
    #expect(recording.sourceName == nil && recording.sourceURL == nil && recording.key == nil)
    #expect(recording.mode == nil)
    #expect(tune.composerNames == [])
    #expect(userTune.learnedFromNames == [])
}
