import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneCommands

/// The settings row of one account, answering pushes by the API's rules for the answers about AI: a no
/// always counts, and a yes only from a device that saw the row as it is stored.
private struct SettingsServer {
    static let photos = "ai_photos_allowed"
    static let text = "ai_text_allowed"
    static let answers = [photos, text]
    static let id = settingsID(clerkUserID: "user_1")

    private(set) var row: JSONObject?
    /// False for a server that leaves its row alone when a push is out of date.
    var takesALateNo = true
    /// False for a server that does not say whether the device held the stored row.
    var saysWhatTheDeviceSaw = true

    var allowed: [Bool] { Self.answers.map { row?[$0] == .bool(true) } }

    private var seq: Int64 {
        if case .integer(let seq) = row?["server_seq"] { seq } else { 0 }
    }

    private var updatedAt: Timestamp {
        if case .string(let time) = row?["updated_at"], let time = Timestamp(iso: time) { time } else { noon }
    }

    /// The answers that another device gives.
    mutating func answerElsewhere(photos: Bool, text: Bool, at time: Timestamp) {
        row = [
            "id": .string(Self.id), "created_at": row?["created_at"] ?? .string(time.iso),
            "updated_at": .string(time.iso),
            "server_seq": .integer(seq + 1), "instruments": .array([]), Self.photos: .bool(photos),
            Self.text: .bool(text),
        ]
    }

    mutating func take(_ push: SettingsPush) throws -> PushResult {
        let data = try #require(push.entry.data)
        // True also when no row is stored, as `seq` is then 0.
        let sawStored = push.base >= seq
        func result(_ status: PushResult.Status, _ row: JSONObject) -> PushResult {
            PushResult(
                table: .userSettings, id: Self.id, status: status, row: row,
                sawLatestRow: sawStored && saysWhatTheDeviceSaw)
        }
        var next = row ?? [:]
        guard row == nil || push.entry.updatedAt > updatedAt else {
            for field in Self.answers
            where takesALateNo && data[field] == .bool(false) && next[field] == .bool(true) {
                next[field] = .bool(false)
                next["server_seq"] = .integer(seq + 1)
            }
            row = next
            return result(.stale, next)
        }
        next = data
        for field in Self.answers {
            let stored = row?[field] ?? .bool(false)
            let counts = row == nil || data[field] == .bool(false) || sawStored
            next[field] = counts ? data[field] ?? stored : stored
        }
        next["id"] = .string(Self.id)
        // The earlier time stays, whoever made the row.
        if case .string(let stored) = row?["created_at"], case .string(let sent) = data["created_at"],
            let storedTime = Timestamp(iso: stored), let sentTime = Timestamp(iso: sent), storedTime < sentTime
        {
            next["created_at"] = .string(stored)
        }
        next["updated_at"] = .string(push.entry.updatedAt.iso)
        next["server_seq"] = .integer(seq + 1)
        row = next
        return result(.applied, next)
    }
}

/// A push that has left the device, with the version of the row that it names.
private struct SettingsPush {
    var entry: OutboxEntry
    var base: Int64
}

@Suite(.timeLimit(.minutes(1))) struct AIPermissionSyncTests {
    private let root = TemporaryRoot()
    private let store: CrosstuneStore
    private let commands: Commands

    init() throws {
        store = try root.open()
        commands = Commands(store: store)
    }

    private func allow(_ kind: AIReadKind, _ allowed: Bool, at time: Int64) async throws {
        try await commands.setAIAllowed(clerkUserID: "user_1", kind: kind, allowed: allowed, at: later(time))
    }

    private func changeAnotherSetting(_ quality: String = "low", at time: Int64) async throws {
        try await commands.setAudioQuality(clerkUserID: "user_1", quality: quality, at: later(time))
    }

    private func leaving() async throws -> SettingsPush {
        let entry = try #require(try await store.pendingChanges(limit: 1).first)
        let row = try await store.read { db in try UserSettings.fetchOne(db, key: SettingsServer.id) }
        return SettingsPush(entry: entry, base: row?.serverSeq ?? 0)
    }

    private func settle(_ push: SettingsPush, with server: inout SettingsServer) async throws {
        let result = try server.take(push)
        try await store.writeDroppingFiles { writer in
            _ = try writer.applyPushResults(sent: [push.entry], results: [result], at: later(90))
        }
    }

    private func pull(_ server: SettingsServer) async throws {
        let row = try #require(server.row)
        try await store.write { writer in try writer.applyPullPage(rows: [(.userSettings, row)], nextSince: 1) }
    }

    /// Pushes what waits once, then pulls.
    private func sync(_ server: inout SettingsServer) async throws {
        try await settle(leaving(), with: &server)
        try await pull(server)
    }

    private func allowedHere() async throws -> [Bool] {
        let row = try await store.read { db in try UserSettings.fetchOne(db, key: SettingsServer.id) }
        return [storedAIAllowed(row, kind: .photos), storedAIAllowed(row, kind: .text)]
    }

    private func waitingAnswers() async throws -> JSONObject {
        let data = try await store.pendingChanges(limit: 1).first?.data ?? [:]
        return data.filter { SettingsServer.answers.contains($0.key) }
    }

    enum Order: CaseIterable { case eachInItsOwnPush, anotherSettingFirst, anotherSettingLast }

    /// The second answer is given while the first push is out, so the answer to that push says no for it.
    @Test(arguments: Order.allCases, [false, true])
    func bothKindsAllowedDuringAPushEndAllowed(order: Order, hasRow: Bool) async throws {
        var server = SettingsServer()
        if hasRow {
            server.answerElsewhere(photos: false, text: false, at: noon)
            try await pull(server)
        }
        switch order {
        case .eachInItsOwnPush: try await allow(.photos, true, at: 1)
        case .anotherSettingFirst: try await changeAnotherSetting(at: 1)
        case .anotherSettingLast:
            try await allow(.photos, true, at: 1)
            try await allow(.text, true, at: 2)
        }
        let first = try await leaving()
        switch order {
        case .eachInItsOwnPush: try await allow(.text, true, at: 3)
        case .anotherSettingFirst:
            try await allow(.photos, true, at: 3)
            try await allow(.text, true, at: 4)
        case .anotherSettingLast: try await changeAnotherSetting(at: 3)
        }

        try await settle(first, with: &server)
        // The row that the first push made comes back while the second change waits.
        try await pull(server)
        #expect(try await allowedHere() == [true, true])
        try await sync(&server)

        #expect(server.allowed == [true, true])
        #expect(try await allowedHere() == [true, true])
        #expect(try await store.pendingChangeCount() == 0)
    }

    enum DuringThePush: CaseIterable { case nothing, anotherSetting, anotherYes }

    /// Another device said no, and this one did not know it when the person said yes.
    @Test(arguments: DuringThePush.allCases)
    func aYesBeforeTheNoWasSeenIsAskedForAgain(during: DuringThePush) async throws {
        var server = SettingsServer()
        server.answerElsewhere(photos: false, text: true, at: noon)
        try await pull(server)
        server.answerElsewhere(photos: false, text: false, at: later(1))
        try await allow(.text, true, at: 2)
        let push = try await leaving()
        switch during {
        case .nothing: break
        case .anotherSetting: try await changeAnotherSetting(at: 3)
        case .anotherYes: try await allow(.text, true, at: 3)
        }

        try await settle(push, with: &server)
        #expect(try await allowedHere() == [false, false])
        #expect(try await waitingAnswers().isEmpty)

        // The person is asked and says yes, now with the no known here.
        try await allow(.text, true, at: 4)
        try await sync(&server)
        #expect(server.allowed == [false, true])
        #expect(try await allowedHere() == [false, true])
        #expect(try await store.pendingChangeCount() == 0)
    }

    enum KnownBefore: CaseIterable {
        case yes, no
        /// Both devices made the first row before either knew of the other's.
        case nothing
    }

    /// The push that is out holds no answer, and its result brings a no that another device gave since.
    @Test(arguments: KnownBefore.allCases)
    func aNoThatComesWithTheResultOfAnotherSettingEndsTheYes(known: KnownBefore) async throws {
        var server = SettingsServer()
        if known != .nothing {
            server.answerElsewhere(photos: false, text: known == .yes, at: noon)
            try await pull(server)
        }
        try await changeAnotherSetting(at: 1)
        // The same no as the one known here can be a second one, given after a yes there.
        server.answerElsewhere(photos: false, text: true, at: later(2))
        server.answerElsewhere(photos: false, text: false, at: later(3))
        try await changeAnotherSetting("standard", at: 4)
        let push = try await leaving()
        try await allow(.text, true, at: 5)

        try await settle(push, with: &server)
        #expect(try await allowedHere() == [false, false])
        #expect(try await waitingAnswers().isEmpty)
        try await sync(&server)
        #expect(server.allowed == [false, false])
    }

    /// The clock of the other device is ahead, so its no has a later time than the yes that answers it.
    @Test func aYesOverANoFromAClockAheadCounts() async throws {
        var server = SettingsServer()
        server.answerElsewhere(photos: false, text: true, at: noon)
        try await pull(server)
        try await changeAnotherSetting(at: 1)
        let push = try await leaving()
        try await changeAnotherSetting("standard", at: 2)
        server.answerElsewhere(photos: false, text: false, at: later(50))
        try await settle(push, with: &server)
        #expect(try await allowedHere() == [false, false])
        // The change that waits keeps the time when the person made it.
        #expect(try await leaving().entry.updatedAt == later(2))

        try await allow(.text, true, at: 3)
        try await sync(&server)
        #expect(server.allowed == [false, true])
        #expect(try await allowedHere() == [false, true])
        #expect(try await store.pendingChangeCount() == 0)
    }

    /// The person is asked once more, instead of a yes that may be older than a no.
    @Test func aNoFromAServerThatDoesNotSayWhatWasSeenEndsTheYes() async throws {
        var server = SettingsServer()
        server.saysWhatTheDeviceSaw = false
        try await changeAnotherSetting(at: 1)
        let push = try await leaving()
        try await allow(.text, true, at: 2)

        try await settle(push, with: &server)
        #expect(try await allowedHere() == [false, false])
        #expect(try await waitingAnswers().isEmpty)
    }

    /// The yes to photos has the server's answer, and the pull after it brings the same row again, which
    /// says no for texts.
    @Test func aYesGivenDuringThePullOfTheSameRowStays() async throws {
        var server = SettingsServer()
        try await allow(.photos, true, at: 1)
        try await settle(leaving(), with: &server)
        try await allow(.text, true, at: 2)
        try await pull(server)
        #expect(try await allowedHere() == [true, true])
        #expect(try await waitingAnswers() == [SettingsServer.text: .bool(true)])

        try await sync(&server)
        #expect(server.allowed == [true, true])
    }

    /// A pull brought a newer row, with other answers, before the result of the push. The result then says
    /// what the server held once.
    @Test(arguments: [true, false])
    func aResultOlderThanTheRowHereStoresNothing(sent: Bool) async throws {
        var server = SettingsServer()
        server.answerElsewhere(photos: false, text: !sent, at: noon)
        try await pull(server)
        try await allow(.text, sent, at: 5)
        let push = try await leaving()
        let answered = server.row
        for time in [1, 2] as [Int64] { server.answerElsewhere(photos: false, text: !sent, at: later(time)) }
        try await pull(server)
        try await store.setMeta(.aiReadingTurnedOff, to: true)
        let seqHere = try await leaving().base

        // The version before the pulled one, with a yes and another quality.
        var row = try #require(answered)
        row["server_seq"] = .integer(seqHere - 1)
        row["audio_quality"] = .string("low")
        row[SettingsServer.photos] = .bool(true)
        row[SettingsServer.text] = .bool(true)
        let result = PushResult(table: .userSettings, id: SettingsServer.id, status: .applied, row: row)
        try await store.writeDroppingFiles { writer in
            _ = try writer.applyPushResults(sent: [push.entry], results: [result], at: later(90))
        }

        #expect(try await allowedHere() == [false, false])
        let stored = try await store.read { db in try UserSettings.fetchOne(db, key: SettingsServer.id) }
        #expect(stored?.serverSeq == seqHere)
        #expect(stored?.audioQuality != "low")
        #expect(try await store.meta(.aiReadingTurnedOff, as: Bool.self) == true)
        // A no that the result does not hold still goes out.
        #expect(try await waitingAnswers() == (sent ? [:] : [SettingsServer.text: .bool(false)]))
        #expect(try await store.pendingChangeCount() == (sent ? 0 : 1))
        if !sent {
            try await sync(&server)
            #expect(server.allowed == [false, false])
        }
    }

    /// The change that waits was never pushed, so it goes out also when the old row has a later time.
    @Test(arguments: [2, 9] as [Int64])
    func aPulledRowOlderThanTheRowHereStoresNothing(oldRowTime: Int64) async throws {
        var server = SettingsServer()
        server.answerElsewhere(photos: true, text: false, at: later(oldRowTime))
        let old = server
        server.answerElsewhere(photos: false, text: false, at: later(3))
        try await pull(server)
        try await allow(.text, true, at: 5)
        try await store.setMeta(.aiReadingTurnedOff, to: true)
        let waiting = try await leaving()

        try await pull(old)

        #expect(try await allowedHere() == [false, true])
        #expect(try await waitingAnswers() == [SettingsServer.text: .bool(true)])
        #expect(try await leaving().base == waiting.base)
        #expect(try await store.meta(.aiReadingTurnedOff, as: Bool.self) == true)
        try await sync(&server)
        #expect(server.allowed == [false, true])
    }

    @Test func aYesAfterAPulledNoCountsAtTheFirstPush() async throws {
        var server = SettingsServer()
        server.answerElsewhere(photos: false, text: true, at: noon)
        try await pull(server)
        try await changeAnotherSetting(at: 5)
        server.answerElsewhere(photos: false, text: false, at: later(2))
        try await pull(server)
        #expect(try await allowedHere() == [false, false])

        try await allow(.text, true, at: 6)
        try await sync(&server)
        #expect(server.allowed == [false, true])
        #expect(try await allowedHere() == [false, true])
    }

    enum NoMeets: CaseIterable {
        case newerRowInAPull
        case newerRowInAResult
        /// The person said no, yes, and no again, the last two while the push was out.
        case resultForTheFirstNo
        case resultForAYes
    }

    /// Whatever row of the server a no meets here, it goes out, and nothing can be sent to AI until then.
    @Test(arguments: NoMeets.allCases)
    func aNoGivenHereAlwaysReachesTheServer(meets: NoMeets) async throws {
        var server = SettingsServer()
        server.answerElsewhere(photos: true, text: true, at: noon)
        try await pull(server)
        try await store.setMeta(.aiReadingTurnedOff, to: true)
        if meets == .resultForAYes {
            try await allow(.text, true, at: 1)
        } else {
            try await allow(.text, false, at: 1)
        }

        // Another device writes the row later, with a yes.
        server.answerElsewhere(photos: true, text: true, at: later(50))
        switch meets {
        case .newerRowInAPull: try await pull(server)
        case .newerRowInAResult:
            server.takesALateNo = false
            try await settle(leaving(), with: &server)
        case .resultForTheFirstNo, .resultForAYes:
            let push = try await leaving()
            try await allow(.text, true, at: 2)
            try await allow(.text, false, at: 3)
            try await store.setMeta(.aiReadingTurnedOff, to: true)
            try await settle(push, with: &server)
        }
        #expect(try await allowedHere() == [true, false])
        #expect(try await waitingAnswers() == [SettingsServer.text: .bool(false)])
        #expect(try await store.meta(.aiReadingTurnedOff, as: Bool.self) == true)

        for _ in 0..<2 where try await store.pendingChangeCount() > 0 {
            try await sync(&server)
            #expect(try await allowedHere() == [true, false])
        }
        #expect(server.allowed == [true, false])
        #expect(try await store.pendingChangeCount() == 0)
    }
}
