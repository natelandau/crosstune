import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneStore

private let accountID = "user_a"

/// One row of each kind the device catalog holds, with the files its recording and scan name.
private struct DeviceCatalogRows {
    let settings = UserSettings(
        id: UserSettings.rowID(clerkUserID: CrosstuneStore.deviceStoreID), createdAt: noon, tunerA4Hz: 442)
    let place = SavedPlace(id: "place-1", createdAt: noon, name: "The Grange", lat: 36.5, lon: -81.2)
    let tune = Tune(id: "tune-1", createdAt: noon, title: "Sally Goodin")
    let userTune = UserTune(id: "user-tune-1", createdAt: noon, tuneID: "tune-1", status: "learning")
    let list = TuneList(id: "list-1", createdAt: noon, name: "Jam")
    let listItem = ListItem(id: "list-item-1", createdAt: noon, listID: "list-1", userTuneID: "user-tune-1")
    let link = RecordingLink(
        id: "link-1", createdAt: noon, tuneID: "tune-1", url: "https://example.com/a", provider: "youtube")
    let recording = Recording(
        id: "recording-1", createdAt: noon, tuneID: "tune-1", source: "microphone", speedPercent: 80,
        pitchCents: -100, placeID: "place-1")
    let loop = RecordingLoop(
        id: "loop-1", createdAt: noon, recordingID: "recording-1", startMs: 0, endMs: 900, color: 2)
    let scan = ScanRecord(id: "scan-1", createdAt: noon, tuneID: "tune-1", width: 800, height: 1000)
    let play = PlayEvent(
        id: "play-1", createdAt: noon, context: "row", startedAt: noon, listenedMs: 30_000, recordingID: "recording-1",
        tuneID: "tune-1")
    let practice = PracticeSession(
        id: "practice-1", createdAt: noon, recordingID: "recording-1", tuneID: "tune-1", startedAt: noon,
        durationMs: 60_000, speedPercent: 80, pitchCents: -100, loopIDs: ["loop-1"])
    let scanView = ScanView(
        id: "scan-view-1", createdAt: noon, tuneID: "tune-1", context: "tune", startedAt: noon, viewedMs: 5_000)
    let audio = Data("audio".utf8)
    let peaks = Data("peaks".utf8)
    let image = Data("image".utf8)

    var syncedIDs: Set<String> {
        [
            place.id, tune.id, userTune.id, list.id, listItem.id, link.id, recording.id, loop.id, scan.id, play.id,
            practice.id, scanView.id,
        ]
    }

    func store(in device: CrosstuneStore) async throws {
        try audio.write(to: device.audioFolder.appending(path: "recording-1.m4a"))
        try peaks.write(to: device.audioFolder.appending(path: "recording-1.peaks"))
        try image.write(to: device.scansFolder.appending(path: "scan-1.jpg"))
        try await device.write { [self] writer in
            try writer.put(settings, at: noon)
            try writer.put(place, at: noon)
            try writer.put(tune, at: noon)
            try writer.put(userTune, at: noon)
            try writer.put(list, at: noon)
            try writer.put(listItem, at: noon)
            try writer.put(link, at: noon)
            try writer.put(recording, at: noon)
            try writer.put(loop, at: noon)
            try writer.put(scan, at: noon)
            try writer.record(play)
            try writer.record(practice)
            try writer.record(scanView)
            try RecordingFile(
                id: recording.id, localState: .captured, fileName: "recording-1.m4a", contentType: "audio/mp4",
                bytes: Int64(audio.count), peaksFileName: "recording-1.peaks", tuneID: tune.id
            ).insert(writer.db)
            try ScanFile(scanID: scan.id, fileName: "scan-1.jpg", origin: .captured).insert(writer.db)
        }
    }
}

private func outboxRowIDs(_ store: CrosstuneStore) async throws -> [String] {
    try await store.read { db in try OutboxEntry.fetchAll(db).map(\.rowID) }
}

@Test(.timeLimit(.minutes(1))) func copyCarriesEveryRowKindAndFile() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    let rows = DeviceCatalogRows()
    try await rows.store(in: device)

    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)

    let accountSettingsID = UserSettings.rowID(clerkUserID: accountID)
    let copied = try await account.read { db in
        (
            settings: try UserSettings.fetchOne(db, key: accountSettingsID),
            place: try SavedPlace.fetchOne(db, key: "place-1"),
            tune: try Tune.fetchOne(db, key: "tune-1"), userTune: try UserTune.fetchOne(db, key: "user-tune-1"),
            list: try TuneList.fetchOne(db, key: "list-1"), listItem: try ListItem.fetchOne(db, key: "list-item-1"),
            link: try RecordingLink.fetchOne(db, key: "link-1"),
            recording: try Recording.fetchOne(db, key: "recording-1"),
            loop: try RecordingLoop.fetchOne(db, key: "loop-1"), scan: try ScanRecord.fetchOne(db, key: "scan-1"),
            play: try PlayEvent.fetchOne(db, key: "play-1"),
            practice: try PracticeSession.fetchOne(db, key: "practice-1"),
            scanView: try ScanView.fetchOne(db, key: "scan-view-1"),
            file: try RecordingFile.fetchOne(db, key: "recording-1"), scanFile: try ScanFile.fetchOne(db, key: "scan-1")
        )
    }
    var settings = rows.settings
    settings.id = accountSettingsID
    #expect(copied.settings == settings)
    #expect(copied.place == rows.place)
    #expect(copied.tune == rows.tune)
    #expect(copied.userTune == rows.userTune)
    #expect(copied.list == rows.list)
    #expect(copied.listItem == rows.listItem)
    #expect(copied.link == rows.link)
    #expect(copied.recording == rows.recording)
    #expect(copied.loop == rows.loop)
    #expect(copied.scan == rows.scan)
    #expect(copied.play == rows.play)
    #expect(copied.practice == rows.practice)
    #expect(copied.scanView == rows.scanView)
    #expect(copied.file?.localState == .captured)
    #expect(copied.file?.fileName == "recording-1.m4a")
    #expect(copied.scanFile?.origin == .captured)
    #expect(try Data(contentsOf: account.audioFolder.appending(path: "recording-1.m4a")) == rows.audio)
    #expect(try Data(contentsOf: account.audioFolder.appending(path: "recording-1.peaks")) == rows.peaks)
    #expect(try Data(contentsOf: account.scansFolder.appending(path: "scan-1.jpg")) == rows.image)
    // The device catalog stays whole until the copy is settled.
    #expect(try Data(contentsOf: device.audioFolder.appending(path: "recording-1.m4a")) == rows.audio)
    #expect(try await device.meta(.deviceCatalogBoundUser, as: String.self) == accountID)
    #expect(try await CatalogCopy.isSettled(device: device, account: account) == false)
}

@Test(.timeLimit(.minutes(1))) func copyKeepsIDs() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    let rows = DeviceCatalogRows()
    try await rows.store(in: device)

    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)

    let queued = try await outboxRowIDs(account)
    #expect(Set(queued) == rows.syncedIDs.union([UserSettings.rowID(clerkUserID: accountID)]))
    #expect(queued.count == rows.syncedIDs.count + 1)
}

@Test(.timeLimit(.minutes(1))) func copyResumesAfterAStopWithoutDuplicates() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    let rows = DeviceCatalogRows()
    try await rows.store(in: device)

    await #expect(throws: Deliberate.self) {
        try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID) { table in
            if table == .tunes { throw Deliberate() }
        }
    }
    #expect(try await account.read { db in try Tune.fetchCount(db) } == 1)
    #expect(try await account.read { db in try UserTune.fetchCount(db) } == 0)
    // The server accepts the tune before the copy starts again.
    try await account.write { writer in
        try OutboxEntry.filter(OutboxEntry.CodingKeys.rowID == "tune-1").deleteAll(writer.db)
    }

    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)
    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)

    let counts = try await account.read { db in
        [
            try Tune.fetchCount(db), try UserTune.fetchCount(db), try ListItem.fetchCount(db),
            try Recording.fetchCount(db), try RecordingFile.fetchCount(db), try ScanFile.fetchCount(db),
            try PlayEvent.fetchCount(db),
        ]
    }
    #expect(counts == [1, 1, 1, 1, 1, 1, 1])
    let queued = try await outboxRowIDs(account)
    #expect(queued.count == Set(queued).count)
    #expect(Set(queued) == rows.syncedIDs.subtracting(["tune-1"]).union([UserSettings.rowID(clerkUserID: accountID)]))
}

@Test(.timeLimit(.minutes(1))) func copyRefusesADeviceCatalogBoundToAnotherAccount() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let other = try root.open("user_b")
    try await DeviceCatalogRows().store(in: device)
    try await device.setMeta(.deviceCatalogBoundUser, to: accountID)

    await #expect(throws: CatalogCopy.BoundToAnotherAccount.self) {
        try await CatalogCopy.copy(from: device, into: other, accountUserID: "user_b")
    }
    #expect(try await other.pendingChangeCount() == 0)
}

@Test(.timeLimit(.minutes(1))) func accountSettingsWin() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    try await DeviceCatalogRows().store(in: device)
    let accountSettings = UserSettings(
        id: UserSettings.rowID(clerkUserID: accountID), createdAt: noon, serverSeq: 3, tunerA4Hz: 440)
    try await account.write { writer in try accountSettings.insert(writer.db) }

    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)

    #expect(try await account.read { db in try UserSettings.fetchAll(db) } == [accountSettings])
    #expect(try await outboxRowIDs(account).contains(accountSettings.id) == false)
}

@Test(.timeLimit(.minutes(1))) func overLimitRecordingsStayOnTheDevice() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    try await storeEntitlement(account, source: nil)
    try await storeAcceptedRecordings(account, count: 5)
    let copiedIDs = (1...20).map { "device-recording-\($0)" }
    try await device.write { writer in
        for (index, id) in copiedIDs.enumerated() {
            let createdAt = later(Int64(60_000 + index))
            try writer.put(Recording(id: id, createdAt: createdAt, tuneID: nil, source: "microphone"), at: createdAt)
            try RecordingFile(id: id, localState: .captured, fileName: "\(id).m4a", bytes: 5).insert(writer.db)
        }
    }
    for id in copiedIDs { try Data("audio".utf8).write(to: device.audioFolder.appending(path: "\(id).m4a")) }

    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)
    let sent = try await account.pendingChanges(limit: 100, recordingLimit: 5)
    try await account.write { writer in
        try writer.applyPushResults(
            sent: sent,
            results: sent.map { entry in
                entry.tableName == .recordings
                    ? PushResult(table: .recordings, id: entry.rowID, status: .invalid, reason: premiumRequiredReason)
                    : PushResult(table: entry.tableName, id: entry.rowID, status: .applied)
            })
    }

    #expect(try await CatalogCopy.isSettled(device: device, account: account))
    let (recordings, files, playing) = try await account.read { db in
        (
            try Recording.fetchAll(db, keys: copiedIDs), try RecordingFile.fetchAll(db, keys: copiedIDs),
            try PlayingRecordings.fetch(db, now: noon.date)
        )
    }
    #expect(recordings.count == 20)
    #expect(files.count == 20)
    #expect(files.allSatisfy { $0.localState == .captured })
    for id in copiedIDs {
        #expect(FileManager.default.fileExists(atPath: account.audioFolder.appending(path: "\(id).m4a").path()))
        #expect(!playing.plays(id))
    }
    #expect(acceptedRecordings(5).allSatisfy { playing.plays($0.id) })
}

@Test(.timeLimit(.minutes(1))) func rowOwnedByAnotherAccountGetsANewID() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    let rows = DeviceCatalogRows()
    try await rows.store(in: device)
    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)
    let sent = try await account.pendingChanges(limit: 100)

    let outcome = try await account.write { writer in
        try writer.applyPushResults(
            sent: sent,
            results: sent.map { entry in
                switch entry.rowID {
                case "tune-1":
                    PushResult(table: .tunes, id: "tune-1", status: .invalid, reason: ownedByAnotherAccountReason)
                case "user-tune-1", "list-item-1", "link-1":
                    PushResult(
                        table: entry.tableName, id: entry.rowID, status: .invalid, reason: "tune_id is not yours")
                default:
                    PushResult(table: entry.tableName, id: entry.rowID, status: .applied)
                }
            })
    }

    #expect(outcome.invalid.isEmpty)
    #expect(outcome.moreToSend)
    let moved = try await account.read { db in
        (
            tunes: try Tune.fetchAll(db), userTune: try UserTune.fetchOne(db, key: "user-tune-1"),
            listItem: try ListItem.fetchOne(db, key: "list-item-1"),
            link: try RecordingLink.fetchOne(db, key: "link-1"),
            file: try RecordingFile.fetchOne(db, key: "recording-1"),
            queued: try OutboxEntry.fetchAll(db).map(\.rowID)
        )
    }
    let newTune = try #require(moved.tunes.first)
    #expect(moved.tunes.count == 1)
    #expect(newTune.id != "tune-1")
    #expect(newTune.title == rows.tune.title)
    #expect(moved.userTune?.tuneID == newTune.id)
    #expect(moved.link?.tuneID == newTune.id)
    #expect(moved.listItem?.userTuneID == "user-tune-1")
    #expect(moved.file?.tuneID == newTune.id)
    #expect(Set(moved.queued).isSuperset(of: [newTune.id, "user-tune-1", "list-item-1", "link-1"]))
    #expect(!moved.queued.contains("tune-1"))
    #expect(try await CatalogCopy.isSettled(device: device, account: account) == false)
}

@Test(.timeLimit(.minutes(1))) func aScanOwnedByAnotherAccountKeepsItsFileUnderItsNewID() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    try await DeviceCatalogRows().store(in: device)
    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)
    let sent = try await account.pendingChanges(limit: 100)

    try await account.write { writer in
        try writer.applyPushResults(
            sent: sent,
            results: [PushResult(table: .scans, id: "scan-1", status: .invalid, reason: ownedByAnotherAccountReason)])
    }

    let (scans, files) = try await account.read { db in (try ScanRecord.fetchAll(db), try ScanFile.fetchAll(db)) }
    let scan = try #require(scans.first)
    #expect(scans.count == 1)
    #expect(scan.id != "scan-1")
    #expect(files.map(\.scanID) == [scan.id])
    #expect(try await outboxRowIDs(account).contains(scan.id))
}

@Test(.timeLimit(.minutes(1))) func finishDeletesTheDeviceCatalog() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    try await DeviceCatalogRows().store(in: device)
    var forgot = false

    try CatalogCopy.finish(device: device, root: root.url) { forgot = true }

    #expect(!DeviceCatalog.exists(root: root.url))
    #expect(forgot)
}
