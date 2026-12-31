import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneCommands

@Suite(.timeLimit(.minutes(1))) struct CreateTuneTests {
    @Test func writesTheTuneAndTheUserTuneWithDefaultsAndQueuesBoth() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        let (tuneID, userTuneID) = try await commands.createTune(
            TuneInput(title: " Cluck Old Hen "), userTune: UserTuneInput(status: "learning"), at: noon)

        let tune = try #require(try await store.read { db in try Tune.fetchOne(db, key: tuneID) })
        #expect(tune.title == "Cluck Old Hen")
        #expect(tune.alternateTitles == [])
        #expect(tune.isCrooked == false)
        #expect(tune.timeSignature == nil)
        #expect(tune.tuneType == nil)
        #expect(tune.modes == [])
        #expect(tune.composerNames == [])
        #expect(tune.composer == nil)
        #expect(tune.deletedAt == nil)
        #expect(tune.serverSeq == 0)
        #expect(tune.createdAt == noon)
        #expect(tune.updatedAt == noon)
        let userTune = try #require(try await store.read { db in try UserTune.fetchOne(db, key: userTuneID) })
        #expect(userTune.tuneID == tuneID)
        #expect(userTune.status == "learning")
        #expect(userTune.archivedAt == nil)

        let queued = try await store.pendingChanges(limit: 10)
        #expect(queued.queuedOps == [QueuedOp(table: .tunes, op: .upsert), QueuedOp(table: .userTunes, op: .upsert)])
        #expect(queued[0].data?.keys.contains("id") == false)
        #expect(queued[1].data?.keys.contains("user_id") == false)
    }

    @Test func createsATuneWithItsTuningsMapOrAnEmptyOne() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        let withMap = try await commands.createTune(
            TuneInput(title: "Sally Ann", tunings: ["guitar": .object(["capo": .integer(2)])]),
            userTune: UserTuneInput(status: "known"))
        let stored = try #require(try await store.read { db in try Tune.fetchOne(db, key: withMap.tuneID) })
        #expect(stored.tunings == ["guitar": .object(["capo": .integer(2)])])

        let without = try await commands.createTune(
            TuneInput(title: "Sally Goodin"), userTune: UserTuneInput(status: "known"))
        let storedWithout = try #require(try await store.read { db in try Tune.fetchOne(db, key: without.tuneID) })
        #expect(storedWithout.tunings == [:])
    }

    @Test func createsATuneWithATypePartModesAndAComposer() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        let (tuneID, _) = try await commands.createTune(
            TuneInput(
                title: "The Kesh", tuneType: "Jig", modes: ["major", "mixolydian"],
                composerNames: ["Ed Haley", " ed haley ", "Trad."]),
            userTune: UserTuneInput(status: "known", learnedFromNames: ["Kevin"]))

        let tune = try #require(try await store.read { db in try Tune.fetchOne(db, key: tuneID) })
        #expect(tune.tuneType == "Jig")
        #expect(tune.modes == ["major", "mixolydian"])
        #expect(tune.composerNames == ["Ed Haley", "Trad."])
        #expect(tune.composer == "Ed Haley, Trad.")
        let userTune = try #require(
            try await store.read { db in try UserTune.filter(Column("tune_id") == tuneID).fetchOne(db) })
        #expect(userTune.learnedFromNames == ["Kevin"])
        #expect(userTune.learnedFrom == "Kevin")
    }

    @Test func rejectsAnEmptyTitle() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        await #expect(throws: CommandError.tuneTitleRequired) {
            try await commands.createTune(TuneInput(title: "  "), userTune: UserTuneInput(status: "known"))
        }
        #expect(try await store.read { db in try Tune.fetchCount(db) } == 0)
    }
}

@Suite(.timeLimit(.minutes(1))) struct UpdateTuneTests {
    @Test func setsTheComposerAndLearnedFromListsWithTheirText() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (tuneID, userTuneID) = try await commands.createTune(
            TuneInput(title: "Angeline", composerNames: ["Trad."]),
            userTune: UserTuneInput(status: "known", learnedFromNames: ["Kevin"]))

        try await commands.updateTuneEntry(
            tuneID: tuneID, userTuneID: userTuneID, tune: TunePatch(composerNames: .value(["Ed Haley", "Trad."])),
            userTune: UserTunePatch(learnedFromNames: .value([])))

        let tune = try #require(try await store.read { db in try Tune.fetchOne(db, key: tuneID) })
        #expect(tune.composerNames == ["Ed Haley", "Trad."])
        #expect(tune.composer == "Ed Haley, Trad.")
        let userTune = try #require(try await store.read { db in try UserTune.fetchOne(db, key: userTuneID) })
        #expect(userTune.learnedFromNames == [])
        #expect(userTune.learnedFrom == nil)
    }

    @Test func bumpsUpdatedAtKeepsOneOutboxEntryPerRowAndIgnoresKeep() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (tuneID, userTuneID) = try await commands.createTune(
            TuneInput(title: "Angeline", key: "A"), userTune: UserTuneInput(status: "known"), at: noon)

        let later5 = later(5 * 60 * 1000)
        try await commands.updateTune(
            tuneID,
            patch: TunePatch(
                tunings: .value([
                    "violin": .object(["tuning": .string("AEAE")]),
                    "five_string_banjo": .object(["tuning": .string("gDGBD")]),
                ])),
            at: later5)
        try await commands.updateUserTune(userTuneID, patch: UserTunePatch(notes: .value("from Bruce")), at: later5)

        let tune = try #require(try await store.read { db in try Tune.fetchOne(db, key: tuneID) })
        #expect(tune.key == "A")
        #expect(
            tune.tunings == [
                "violin": .object(["tuning": .string("AEAE")]),
                "five_string_banjo": .object(["tuning": .string("gDGBD")]),
            ])
        #expect(tune.updatedAt == later5)
        let userTune = try #require(try await store.read { db in try UserTune.fetchOne(db, key: userTuneID) })
        #expect(userTune.notes == "from Bruce")
        #expect(try await store.pendingChangeCount() == 2)
        let tuneChange = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == tuneID })
        #expect(
            tuneChange.data?["tunings"]
                == .object([
                    "violin": .object(["tuning": .string("AEAE")]),
                    "five_string_banjo": .object(["tuning": .string("gDGBD")]),
                ]))
    }

    @Test func archivesAndUnarchivesThroughArchivedAt() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (_, userTuneID) = try await commands.createTune(
            TuneInput(title: "X"), userTune: UserTuneInput(status: "known"), at: noon)

        try await commands.setArchived(userTuneID, archived: true, at: noon)
        var userTune = try #require(try await store.read { db in try UserTune.fetchOne(db, key: userTuneID) })
        #expect(userTune.archivedAt == noon)

        try await commands.setArchived(userTuneID, archived: false, at: later(1))
        userTune = try #require(try await store.read { db in try UserTune.fetchOne(db, key: userTuneID) })
        #expect(userTune.archivedAt == nil)
    }

    @Test func setPlaySourceSetsOneAndClearsTheOther() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (_, userTuneID) = try await commands.createTune(
            TuneInput(title: "X"), userTune: UserTuneInput(status: "known"), at: noon)

        try await commands.setPlaySource(userTuneID, to: .recording(id: "r1"), at: later(1))
        var userTune = try #require(try await store.read { db in try UserTune.fetchOne(db, key: userTuneID) })
        #expect(userTune.playRecordingID == "r1")
        #expect(userTune.playLinkID == nil)
        #expect(userTune.updatedAt == later(1))

        try await commands.setPlaySource(userTuneID, to: .link(id: "l1"), at: later(2))
        userTune = try #require(try await store.read { db in try UserTune.fetchOne(db, key: userTuneID) })
        #expect(userTune.playRecordingID == nil)
        #expect(userTune.playLinkID == "l1")

        let entry = try #require(try await store.pendingChanges(limit: 10).last)
        #expect(entry.data?["play_link_id"] == .string("l1"))
        #expect(entry.data?["play_recording_id"] == .null)
    }

    @Test func setPlaySourceNilClearsBoth() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (_, userTuneID) = try await commands.createTune(
            TuneInput(title: "X"), userTune: UserTuneInput(status: "known"), at: noon)
        try await commands.setPlaySource(userTuneID, to: .recording(id: "r1"), at: later(1))

        try await commands.setPlaySource(userTuneID, to: nil, at: later(2))

        let userTune = try #require(try await store.read { db in try UserTune.fetchOne(db, key: userTuneID) })
        #expect(userTune.playRecordingID == nil)
        #expect(userTune.playLinkID == nil)
    }

    @Test func setPlaySourceRejectsAMissingOrDeletedUserTune() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (tuneID, userTuneID) = try await commands.createTune(
            TuneInput(title: "X"), userTune: UserTuneInput(status: "known"), at: noon)
        try await store.write { writer in try writer.deleteCascading(.tunes, id: tuneID, at: later(1)) }

        await #expect(throws: CommandError.tuneNotFound) {
            try await commands.setPlaySource(userTuneID, to: .link(id: "l1"))
        }
        await #expect(throws: CommandError.tuneNotFound) {
            try await commands.setPlaySource("missing", to: nil)
        }
    }

    @Test func rejectsATitleThatTrimsToNothing() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (tuneID, _) = try await commands.createTune(
            TuneInput(title: "Angeline"), userTune: UserTuneInput(status: "known"))

        await #expect(throws: CommandError.tuneTitleRequired) {
            try await commands.updateTune(tuneID, patch: TunePatch(title: .value("  ")))
        }
    }

    @Test func rejectsAMissingTune() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        await #expect(throws: CommandError.tuneNotFound) {
            try await commands.updateTune("missing", patch: TunePatch(key: .value("A")))
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct UpdateTuneEntryTests {
    @Test func leavesARowAloneWhenItsPatchKeepsEveryField() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let ids = try await commands.createTune(TuneInput(title: "Angeline"), userTune: UserTuneInput(status: "known"))
        try await store.write { writer in try OutboxEntry.deleteAll(writer.db) }

        try await commands.updateTuneEntry(
            tuneID: ids.tuneID, userTuneID: ids.userTuneID, tune: TunePatch(),
            userTune: UserTunePatch(status: .value("learning")))

        #expect(try await store.pendingChanges(limit: 10).queuedOps == [QueuedOp(table: .userTunes, op: .upsert)])
    }

    @Test func writesNeitherRowWhenTheUserTuneWriteFails() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (tuneID, userTuneID) = try await commands.createTune(
            TuneInput(title: "Angeline"), userTune: UserTuneInput(status: "known"))
        try await store.write { writer in
            try OutboxEntry.deleteAll(writer.db)
            _ = try UserTune.deleteOne(writer.db, key: userTuneID)
        }

        await #expect(throws: CommandError.tuneNotFound) {
            try await commands.updateTuneEntry(
                tuneID: tuneID, userTuneID: userTuneID, tune: TunePatch(key: .value("A")),
                userTune: UserTunePatch(notes: .value("from Bruce")))
        }

        let tune = try #require(try await store.read { db in try Tune.fetchOne(db, key: tuneID) })
        #expect(tune.key == nil)
        #expect(try await store.pendingChangeCount() == 0)
    }
}

struct PatchEmptinessTests {
    /// Each field set on its own. A field added to a patch without joining `isEmpty` fails the
    /// count check here, which is the reminder to add it to both.
    @Test func countsEveryTuneFieldAsAChange() {
        let each: [TunePatch] = [
            TunePatch(title: .value("x")), TunePatch(alternateTitles: .value([])), TunePatch(genre: .value(nil)),
            TunePatch(lyrics: .value(nil)), TunePatch(key: .value(nil)), TunePatch(tuneType: .value(nil)),
            TunePatch(modes: .value([])), TunePatch(composerNames: .value([])), TunePatch(tunings: .value([:])),
            TunePatch(partStructure: .value(nil)), TunePatch(timeSignature: .value(nil)),
            TunePatch(isCrooked: .value(true)),
        ]
        #expect(Mirror(reflecting: TunePatch()).children.count == each.count)
        #expect(each.allSatisfy { !$0.isEmpty })
        #expect(TunePatch().isEmpty)
    }

    @Test func countsEveryUserTuneFieldAsAChange() {
        let each: [UserTunePatch] = [
            UserTunePatch(status: .value("known")), UserTunePatch(learnedFromNames: .value([])),
            UserTunePatch(learnedOn: .value(nil)), UserTunePatch(notes: .value(nil)),
        ]
        #expect(Mirror(reflecting: UserTunePatch()).children.count == each.count)
        #expect(each.allSatisfy { !$0.isEmpty })
        #expect(UserTunePatch().isEmpty)
    }
}
