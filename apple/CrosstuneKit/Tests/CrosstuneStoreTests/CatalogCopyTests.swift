import CrosstuneTestSupport
import Foundation
import GRDB
import Synchronization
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

/// Copies the device catalog, pushes everything once, answers each change with `answer`, and
/// stores every applied row as the server holding it, with its file uploaded.
private func copyAndPush(
    _ device: CrosstuneStore, into account: CrosstuneStore,
    answer: @escaping @Sendable (OutboxEntry) -> PushResult
) async throws {
    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)
    let sent = try await account.pendingChanges(limit: 100)
    try await account.write { writer in
        let results = sent.map(answer)
        try writer.applyPushResults(sent: sent, results: results)
        for result in results where result.status == .applied {
            try writer.db.execute(
                sql: "UPDATE \(result.table.rawValue) SET server_seq = 1 WHERE id = ?", arguments: [result.id])
        }
        try writer.db.execute(sql: "UPDATE recording_files SET local_state = 'uploaded'")
        try writer.db.execute(sql: "UPDATE scan_files SET origin = 'downloaded'")
    }
}

@Sendable private func applied(_ entry: OutboxEntry) -> PushResult {
    PushResult(table: entry.tableName, id: entry.rowID, status: .applied)
}

private let tuneNotYoursReason = "tune_id does not reference one of your tunes"

@Test(.timeLimit(.minutes(1))) func copyCarriesEveryRowKindAndFile() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    let rows = DeviceCatalogRows()
    try await rows.store(in: device)
    let place = PlaceToName(recordingID: rows.recording.id, place: Coordinate(lat: 36.5, lon: -81.2, accuracyM: 8))
    try await device.write { writer in
        try writer.setMeta(.placesToName, to: [place])
        try writer.setMeta(.keepOffline, to: true)
        try writer.setMeta(.aiReadingTurnedOff, to: true)
        try writer.setMeta(.listShowArchived, to: true)
    }
    try await account.setMeta(.listShowArchived, to: false)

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
    #expect(try await account.read { db in try StoreWriter.placesToName(in: db) } == [place])
    #expect(try await account.meta(.keepOffline, as: Bool.self) == true)
    #expect(try await account.meta(.aiReadingTurnedOff, as: Bool.self) == true)
    #expect(try await account.meta(.listShowArchived, as: Bool.self) == false)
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
    try await device.setMeta(.aiReadingTurnedOff, to: true)

    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)

    #expect(try await account.read { db in try UserSettings.fetchAll(db) } == [accountSettings])
    #expect(try await account.meta(.aiReadingTurnedOff, as: Bool.self) == nil)
    #expect(try await outboxRowIDs(account).contains(accountSettings.id) == false)
}

/// An answer about AI that the person gave without an account goes to the account, and one they never
/// gave does not. Before the first pull, an account with its own answer looks like one with none, so a
/// yes stays behind.
@Test(.timeLimit(.minutes(1)), arguments: [false, true], [false, true])
func copySendsOnlyTheAnswersAboutAIGivenOnThisDevice(isAllowed: Bool, hasPulled: Bool) async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    let settings = UserSettings(
        id: UserSettings.rowID(clerkUserID: CrosstuneStore.deviceStoreID), createdAt: noon,
        aiPhotosAllowed: isAllowed)
    try await device.write { writer in
        try writer.put(settings, changed: ["ai_photos_allowed"], at: noon)
    }
    if hasPulled { try await account.write { writer in try writer.applyPullPage(rows: [], nextSince: 0) } }

    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)

    let data = try #require(try await account.pendingChanges(limit: 1).first?.data)
    let isCopied = hasPulled || !isAllowed
    #expect(data["ai_photos_allowed"] == (isCopied ? .bool(isAllowed) : nil))
    #expect(data.keys.contains("ai_text_allowed") == false)
    let stored = try await account.read { db in try UserSettings.fetchAll(db) }
    #expect(stored.map(\.aiPhotosAllowed) == [isCopied ? isAllowed : nil])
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

/// A copied recording the server refuses never uploads, and the device catalog keeps it, so its
/// file holds up neither sign-out nor the copy. One the server took still waits for its upload.
@Test(.timeLimit(.minutes(1)), arguments: [true, false])
func aRefusedCopiedRecordingIsNotUnsentWork(isRefused: Bool) async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    let id = "device-recording"
    try await device.write { writer in
        try writer.put(Recording(id: id, createdAt: noon, tuneID: nil, source: "microphone"), at: noon)
        try RecordingFile(id: id, localState: .captured, fileName: "\(id).m4a", bytes: 5).insert(writer.db)
    }
    try Data("audio".utf8).write(to: device.audioFolder.appending(path: "\(id).m4a"))

    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)
    let sent = try await account.pendingChanges(limit: 100, recordingLimit: 5)
    try await account.write { writer in
        try writer.applyPushResults(
            sent: sent,
            results: sent.map { entry in
                isRefused && entry.rowID == id
                    ? PushResult(table: entry.tableName, id: entry.rowID, status: .invalid, reason: "invalid row")
                    : PushResult(table: entry.tableName, id: entry.rowID, status: .applied)
            })
    }

    #expect(account.isKeptByAClear == !isRefused)
    #expect(try await CatalogCopy.hasWorkUnderWay(in: account) == !isRefused)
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
                case "user-tune-1", "link-1", "play-1", "practice-1":
                    PushResult(table: entry.tableName, id: entry.rowID, status: .invalid, reason: tuneNotYoursReason)
                case "list-item-1":
                    PushResult(
                        table: .listItems, id: "list-item-1", status: .invalid,
                        reason: "user_tune_id does not reference one of your user_tunes")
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
            play: try PlayEvent.fetchOne(db, key: "play-1"),
            practice: try PracticeSession.fetchOne(db, key: "practice-1"),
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
    #expect(moved.play?.tuneID == newTune.id)
    #expect(moved.practice?.tuneID == newTune.id)
    #expect(
        Set(moved.queued).isSuperset(of: [newTune.id, "user-tune-1", "list-item-1", "link-1", "play-1", "practice-1"]))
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

/// The device catalog goes only once the server accepted every copied row: a row it refuses for
/// any reason but the plan keeps the device catalog, and a refused event stays in the account too.
@Test(.timeLimit(.minutes(1)), arguments: [nil, "tune-1", "play-1"])
func aRowTheServerRefusesKeepsTheDeviceCatalog(refusedID: String?) async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    try await DeviceCatalogRows().store(in: device)

    try await copyAndPush(device, into: account) { entry in
        entry.rowID == refusedID
            ? PushResult(table: entry.tableName, id: entry.rowID, status: .invalid, reason: "invalid fields: x")
            : applied(entry)
    }

    #expect(try await CatalogCopy.isSettled(device: device, account: account) == (refusedID == nil))
    #expect(try await account.read { db in try PlayEvent.exists(db, key: "play-1") })
}

@Test(.timeLimit(.minutes(1))) func aRefusedRowThePersonDeletesNoLongerKeepsTheDeviceCatalog() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    try await DeviceCatalogRows().store(in: device)
    try await copyAndPush(device, into: account) { entry in
        entry.rowID == "list-1"
            ? PushResult(table: .lists, id: "list-1", status: .invalid, reason: "invalid fields: x")
            : applied(entry)
    }
    try await account.write { writer in try writer.tombstone(TuneList.self, id: "list-1") }
    let sent = try await account.pendingChanges(limit: 100)

    try await account.write { writer in
        try writer.applyPushResults(
            sent: sent, results: [PushResult(table: .lists, id: "list-1", status: .invalid, reason: "not found")])
    }

    #expect(sent.map(\.rowID) == ["list-1"])
    #expect(try await CatalogCopy.isSettled(device: device, account: account))
}

@Test(.timeLimit(.minutes(1))) func aRefusedEventGoesAgainWhenItsTuneTakesANewIDLater() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    try await DeviceCatalogRows().store(in: device)
    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)
    let first = try await account.pendingChanges(limit: 100).filter { $0.rowID != "tune-1" }
    try await account.write { writer in
        try writer.applyPushResults(
            sent: first,
            results: first.map { entry in
                entry.rowID == "play-1"
                    ? PushResult(table: .playEvents, id: "play-1", status: .invalid, reason: tuneNotYoursReason)
                    : applied(entry)
            })
    }
    let second = try await account.pendingChanges(limit: 100)

    try await account.write { writer in
        try writer.applyPushResults(
            sent: second,
            results: [PushResult(table: .tunes, id: "tune-1", status: .invalid, reason: ownedByAnotherAccountReason)])
    }

    let (play, tunes, queued) = try await account.read { db in
        (try PlayEvent.fetchOne(db, key: "play-1"), try Tune.fetchAll(db), try OutboxEntry.fetchAll(db).map(\.rowID))
    }
    #expect(second.map(\.rowID) == ["tune-1"])
    #expect(play?.tuneID == tunes.first?.id)
    #expect(play?.tuneID != "tune-1")
    #expect(queued.contains("play-1"))
}

@Test(.timeLimit(.minutes(1))) func copyAfterANewIDKeepsOneRowEach() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    try await DeviceCatalogRows().store(in: device)
    try await copyAndPush(device, into: account) { entry in
        ["tune-1", "recording-1"].contains(entry.rowID)
            ? PushResult(table: entry.tableName, id: entry.rowID, status: .invalid, reason: ownedByAnotherAccountReason)
            : applied(entry)
    }
    let queuedBefore = try await outboxRowIDs(account)

    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)

    let after = try await account.read { db in
        (tunes: try Tune.fetchAll(db), recordings: try Recording.fetchAll(db), files: try RecordingFile.fetchAll(db))
    }
    #expect(after.tunes.count == 1)
    #expect(after.recordings.count == 1)
    #expect(after.tunes.first?.id != "tune-1")
    #expect(after.recordings.first?.id != "recording-1")
    #expect(after.files.map(\.id) == after.recordings.map(\.id))
    #expect(try await outboxRowIDs(account) == queuedBefore)
    #expect(CrosstuneStore.fileNames(in: account.audioFolder) == ["recording-1.m4a", "recording-1.peaks"])
}

@Test(.timeLimit(.minutes(1))) func finishDeletesTheDeviceCatalogOnlyOnceSettled() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    try await DeviceCatalogRows().store(in: device)
    try await CatalogCopy.copy(from: device, into: account, accountUserID: accountID)

    await #expect(throws: CatalogCopy.NotSettled.self) {
        try await CatalogCopy.finish(device: device, account: account, root: root.url)
    }
    #expect(DeviceCatalog.exists(root: root.url))

    try await copyAndPush(device, into: account, answer: applied)
    try await CatalogCopy.finish(device: device, account: account, root: root.url)

    #expect(!DeviceCatalog.exists(root: root.url))
    #expect(try await account.read { db in try CopiedRow.fetchCount(db) } == 0)
}

/// The device catalog's recovered files are the only copy of their audio, so a settled copy
/// moves them into the account's recovered folder, beside any of the same name, before the
/// catalog goes.
@Test(.timeLimit(.minutes(1))) func finishMovesTheRecoveredFilesIntoTheAccount() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    try await DeviceCatalogRows().store(in: device)
    let deviceScans = device.recoveredFolder.appending(path: "scans", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: deviceScans, withIntermediateDirectories: true)
    try Data([1]).write(to: device.recoveredFolder.appending(path: "lost.m4a"))
    try Data([2]).write(to: deviceScans.appending(path: "lost.jpg"))
    try FileManager.default.createDirectory(at: account.recoveredFolder, withIntermediateDirectories: true)
    try Data([3]).write(to: account.recoveredFolder.appending(path: "lost.m4a"))
    try await copyAndPush(device, into: account, answer: applied)

    try await CatalogCopy.finish(device: device, account: account, root: root.url)

    #expect(!DeviceCatalog.exists(root: root.url))
    let moved = account.recoveredFiles()
    #expect(moved.count == 3)
    #expect(Set(try moved.map { try Data(contentsOf: $0.url) }) == [Data([1]), Data([2]), Data([3])])
    #expect(moved.filter { $0.relativePath.hasPrefix("scans/") }.map(\.fileName) == ["lost.jpg"])
}

/// The recovered files a finish moves change no row the account's screens watch, so the finish
/// tells every observer of the account to read again, as the export's counts do.
@Test(.timeLimit(.minutes(1))) func finishTellsTheAccountsObserversToReadAgain() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    let account = try root.open(accountID)
    try await DeviceCatalogRows().store(in: device)
    try FileManager.default.createDirectory(at: device.recoveredFolder, withIntermediateDirectories: true)
    try Data([1]).write(to: device.recoveredFolder.appending(path: "lost.m4a"))
    try await copyAndPush(device, into: account, answer: applied)
    final class Changes: Sendable { let count = Mutex(0) }
    let changes = Changes()
    let watching = DatabaseRegionObservation(tracking: Recording.all()).start(
        in: account.database, onError: { Issue.record($0) }, onChange: { _ in changes.count.withLock { $0 += 1 } })
    defer { watching.cancel() }

    try await CatalogCopy.finish(device: device, account: account, root: root.url)

    #expect(changes.count.withLock { $0 } > 0)
}

/// A copy that settled but whose catalog stayed, as when the finish stopped partway, moves the
/// catalog's recovered files into the account it settled into when it is cleared later.
@Test func clearingASettledCatalogMovesItsRecoveredFilesIntoTheAccount() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    try FileManager.default.createDirectory(at: device.recoveredFolder, withIntermediateDirectories: true)
    try Data([1]).write(to: device.recoveredFolder.appending(path: "lost.m4a"))
    try await device.setMeta(.deviceCatalogBoundUser, to: accountID)
    try await device.setMeta(.deviceCatalogSettledInto, to: accountID)
    try device.close()

    #expect(try CrosstuneStore.clearSettledDeviceCatalog(root: root.url) == .cleared)

    #expect(!DeviceCatalog.exists(root: root.url))
    let accountRecovered = root.url.appending(path: accountID).appending(path: "Recovered")
    #expect(try CrosstuneStore.recoveredFiles(in: accountRecovered).map(\.fileName) == ["lost.m4a"])
}

/// Every column that names a row by ID is rewritten when a copied row takes a new ID, or is named
/// here as one that never names a copied row.
@Test func everyIDColumnIsRewrittenOnANewIDOrNamedAsNever() async throws {
    let root = TemporaryRoot()
    let store = try root.open(accountID)
    let neverCopiedRowReferences: Set<String> = [
        // Split IDs name a split, not a row.
        "recordings.split_id", "recordings.created_by_split_id", "recordings.split_completed_id",
        // Pulled only, so never about a copied row.
        "status_changes.user_tune_id",
        // The place's ID at Apple Maps.
        "places.apple_place_id",
        // Bookkeeping that names rows by ID on purpose.
        "outbox.row_id", "copied_rows.device_id", "copied_rows.account_id",
    ]
    let columns = try await store.read { db in
        var columns: Set<String> = []
        for table in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'") {
            for column in try db.columns(in: table)
            where column.name.hasSuffix("_id") || column.name.hasSuffix("_ids") {
                columns.insert("\(table).\(column.name)")
            }
        }
        return columns
    }
    let rewritten = Set(StoreWriter.idReferences.map { "\($0.child).\($0.column)" })
        .union(["practice_sessions.loop_ids"])
        .filter { $0.hasSuffix("_id") || $0.hasSuffix("_ids") }

    #expect(columns.subtracting(neverCopiedRowReferences) == rewritten)
}
