import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneCommands

private func plan(
    _ tunes: [PlannedTune], list: ImportListChoice = .none, turnOn: [String] = []
) -> ImportPlan {
    ImportPlan(tunes: tunes, list: list, turnOn: turnOn, clerkUserID: "user_1")
}

private func newTunes(_ titles: [String]) -> [PlannedTune] {
    titles.map { title in
        .new(row: title, tune: TuneInput(title: title), userTune: UserTuneInput(status: "known"), links: [])
    }
}

private func merge(
    _ found: FoundTune, into userTuneID: String, row: String = "merged", links: [LinkInput] = []
) -> PlannedTune {
    .merge(row: row, userTuneID: userTuneID, found: found, links: links)
}

private func catalogTune(_ store: CrosstuneStore, _ userTuneID: String) async throws -> CatalogTune {
    try await store.read { db in
        let userTune = try #require(try UserTune.fetchOne(db, key: userTuneID))
        return CatalogTune(tune: try #require(try Tune.fetchOne(db, key: userTune.tuneID)), userTune: userTune)
    }
}

private func listedUserTuneIDs(_ store: CrosstuneStore, _ listID: String) async throws -> [String] {
    try await store.read { db in
        activeByPosition(try ListItem.filter(Column("list_id") == listID).fetchAll(db)).map(\.userTuneID)
    }
}

@Suite(.timeLimit(.minutes(1))) struct ImportTunesTests {
    @Test func addsMergesAndListsInOneWriteInOrder() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let held = try await commands.createTune(
            TuneInput(title: "Cluck Old Hen"), userTune: UserTuneInput(status: "learning"))
        let link = LinkInput(url: "https://example.com/joy", provider: "other", title: "Joy")

        let result = try await commands.importTunes(
            plan(
                [
                    .new(
                        row: "row-0", tune: TuneInput(title: "Soldier’s Joy", genre: "Old-time", key: "D"),
                        userTune: UserTuneInput(status: "known", learnedFromNames: ["Ann"]), links: [link]),
                    merge(FoundTune(title: "cluck old hen", key: "A", status: "known"), into: held.userTuneID),
                    .new(
                        row: "row-2", tune: TuneInput(title: "Lost Girl"),
                        userTune: UserTuneInput(status: "want_to_learn"), links: []),
                ], list: .new(name: "Imported 2026-10-09")))

        #expect(result.added == 2)
        #expect(result.merged == 1)
        #expect(result.listCreated)
        #expect(result.userTuneIDs.count == 3)
        #expect(result.userTuneIDs[1] == held.userTuneID)
        var entries: [CatalogTune] = []
        for id in result.userTuneIDs { entries.append(try await catalogTune(store, id)) }
        #expect(entries.map(\.tune.title) == ["Soldier’s Joy", "Cluck Old Hen", "Lost Girl"])
        #expect(entries.map(\.tune.key) == ["D", "A", nil])
        #expect(entries.map(\.tune.genre) == ["Old-time", nil, nil])
        #expect(entries.map(\.userTune.status) == ["known", "learning", "want_to_learn"])
        #expect(entries.map(\.userTune.learnedFromNames) == [["Ann"], [], []])
        let links = try await store.read { db in try RecordingLink.fetchAll(db) }
        #expect(links.map(\.tuneID) == [entries[0].tune.id])
        #expect(links.map(\.title) == ["Joy"])
        let lists = try await store.read { db in try TuneList.fetchAll(db) }
        #expect(lists.map(\.name) == ["Imported 2026-10-09"])
        let listID = try #require(result.listID)
        #expect(lists.map(\.id) == [listID])
        #expect(try await listedUserTuneIDs(store, listID) == result.userTuneIDs)
        let queued = Set(try await store.pendingChanges(limit: 50).map(\.rowID))
        #expect(queued.isSuperset(of: entries.flatMap { [$0.tune.id, $0.userTune.id] } + links.map(\.id) + [listID]))
    }

    @Test func mergesIntoTheTuneAsItIsNow() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let held = try await commands.createTune(
            TuneInput(title: "Cluck Old Hen"), userTune: UserTuneInput(status: "learning"))
        let stored = LinkInput(url: "https://example.com/1", provider: "other")
        let added = LinkInput(url: "https://example.com/2", provider: "other", title: "Two", artworkURL: "art")
        let removed = LinkInput(url: "https://example.com/3", provider: "other")
        try await commands.addLink(tuneID: held.tuneID, link: stored)
        let removedID = try await commands.addLink(tuneID: held.tuneID, link: removed)
        let first = merge(
            FoundTune(title: "Cluck", key: "A", genre: "Irish", notes: "First"), into: held.userTuneID, row: "row-0",
            links: [stored, added, removed])
        let second = merge(
            FoundTune(title: "Cluck", key: "D", tuneType: "reel", notes: "Second"), into: held.userTuneID,
            row: "row-1", links: [added])
        // Edits after the review, which the merge reads
        try await commands.updateTune(held.tuneID, patch: TunePatch(genre: .value("Old-time")))
        try await commands.removeLink(removedID)

        let result = try await commands.importTunes(plan([first, second]))

        #expect(result.userTuneIDs == [held.userTuneID, held.userTuneID])
        #expect(result.merged == 2)
        let entry = try await catalogTune(store, held.userTuneID)
        #expect(entry.tune.title == "Cluck Old Hen")
        #expect(entry.tune.genre == "Old-time")
        // The second row finds what the first one filled
        #expect(entry.tune.key == "A")
        #expect(entry.tune.tuneType == "reel")
        #expect(entry.userTune.notes == "First")
        #expect(entry.userTune.status == "learning")
        let links = try await store.read { db in activeByPosition(try RecordingLink.fetchAll(db)) }
        #expect(links.map(\.url) == [stored, added, removed].map(\.url))
        #expect(links.map(\.artworkURL) == [nil, "art", nil])
    }

    /// `String` calls the two addresses equal, and a server need not.
    @Test func aMergeAddsALinkThatDiffersOnlyInUnicodeForm() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let held = try await commands.createTune(
            TuneInput(title: "Fête"), userTune: UserTuneInput(status: "known"))
        let stored = LinkInput(url: "https://example.com/f\u{EA}te", provider: "other")
        let found = LinkInput(url: "https://example.com/fe\u{302}te", provider: "other")
        try await commands.addLink(tuneID: held.tuneID, link: stored)

        _ = try await commands.importTunes(
            plan([merge(FoundTune(title: "Fête"), into: held.userTuneID, links: [stored, found])]))

        let links = try await store.read { db in activeByPosition(try RecordingLink.fetchAll(db)) }
        #expect(links.map { Array($0.url.utf8) } == [stored, found].map { Array($0.url.utf8) })
    }

    @Test func aMergeIntoAGoneTuneWritesNothingAndNamesItsRow() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let held = try await commands.createTune(
            TuneInput(title: "Cluck Old Hen"), userTune: UserTuneInput(status: "known"))
        let deleted = try await commands.createTune(
            TuneInput(title: "Lost Girl"), userTune: UserTuneInput(status: "known"))
        try await commands.deleteTune(deleted.tuneID, deleteRecordings: false)
        let queuedBefore = try await store.pendingChanges(limit: 50)

        await #expect(throws: CommandError.importTargetsGone(rows: ["row-1", "row-3"])) {
            try await commands.importTunes(
                plan(
                    newTunes(["A"]) + [
                        merge(FoundTune(title: "Lost Girl", key: "A"), into: deleted.userTuneID, row: "row-1"),
                        merge(FoundTune(title: "Cluck Old Hen", key: "A"), into: held.userTuneID, row: "row-2"),
                        merge(FoundTune(title: "Missing"), into: "missing", row: "row-3"),
                    ], list: .new(name: "Jam"), turnOn: ["violin"]))
        }

        #expect(try await store.pendingChanges(limit: 50) == queuedBefore)
        #expect(try await catalogTune(store, held.userTuneID).tune.key == nil)
        #expect(try await store.read { db in try Tune.fetchCount(db) } == 2)
        #expect(try await store.read { db in try TuneList.fetchCount(db) } == 0)
        #expect(try await store.read { db in try UserSettings.fetchCount(db) } == 0)
    }

    @Test func aMergeBringsAnArchivedTuneBack() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let held = try await commands.createTune(
            TuneInput(title: "Cluck Old Hen"), userTune: UserTuneInput(status: "known"))
        try await commands.setArchived(held.userTuneID, archived: true)

        _ = try await commands.importTunes(plan([merge(FoundTune(title: "Cluck Old Hen"), into: held.userTuneID)]))

        #expect(try await catalogTune(store, held.userTuneID).isArchived == false)
        let entry = try #require(try await store.pendingChanges(limit: 50).first { $0.rowID == held.userTuneID })
        #expect(entry.data?["archived_at"] == .null)
    }

    @Test(
        arguments: [
            (
                stored: ["violin", "harmonica"], turnOn: ["guitar", "violin"],
                expected: ["violin", "guitar", "harmonica"]
            ),
            (stored: nil, turnOn: ["guitar"], expected: ["guitar"]),
            (stored: ["violin"], turnOn: ["violin"], expected: ["violin"]),
            (stored: ["violin"], turnOn: [], expected: ["violin"]),
        ] as [(stored: [String]?, turnOn: [String], expected: [String])])
    func turnsOnInstrumentsAndKeepsTheOthers(stored: [String]?, turnOn: [String], expected: [String]) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = settingsID(clerkUserID: "user_1")
        if let stored {
            try await store.write { writer in
                try writer.put(
                    UserSettings(id: id, createdAt: noon, audioQuality: "high", instruments: stored), at: noon)
            }
        }

        _ = try await Commands(store: store).importTunes(plan(newTunes(["A"]), turnOn: turnOn))

        let row = try #require(try await store.read { db in try UserSettings.fetchOne(db, key: id) })
        #expect(row.instruments == expected)
        #expect(row.audioQuality == (stored == nil ? UserSettings.defaultAudioQuality : "high"))
        // A row that already has them stays as it is, so it never replaces a newer edit elsewhere
        #expect((row.updatedAt == noon) == (stored == expected))
    }

    @Test func addsToAnExistingListAfterItsItemsAndNoTuneTwice() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let listID = try await commands.createList("Jam")
        let first = try await commands.createTune(
            TuneInput(title: "Existing"), userTune: UserTuneInput(status: "known")
        ).userTuneID
        try await commands.addToList(listID, userTuneID: first)
        let before = try await store.read { db in try ListItem.filter(Column("list_id") == listID).fetchAll(db) }

        let other = try await commands.createTune(
            TuneInput(title: "Other"), userTune: UserTuneInput(status: "known")
        ).userTuneID

        let result = try await commands.importTunes(
            plan(
                newTunes(["A"]) + [
                    merge(FoundTune(title: "Existing"), into: first), merge(FoundTune(title: "Other"), into: other),
                    merge(FoundTune(title: "Other"), into: other),
                ] + newTunes(["B"]), list: .existing(listID: listID)))

        #expect(result.listID == listID)
        #expect(result.listCreated == false)
        let items = try await store.read { db in try ListItem.filter(Column("list_id") == listID).fetchAll(db) }
        // A tune already on the list keeps its place, and no tune is on it twice
        let new = result.userTuneIDs
        #expect(activeByPosition(items).map(\.userTuneID) == [first, new[0], other, new[4]])
        #expect(items.filter { $0.userTuneID == first } == before)
    }

    @Test func writesNothingWhenTheListIsGone() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let goneID = try await commands.createList("Gone")
        try await commands.deleteList(goneID)
        let queuedBefore = try await store.pendingChanges(limit: 50).count

        for choice in [ImportListChoice.existing(listID: "missing"), .existing(listID: goneID)] {
            await #expect(throws: CommandError.listNotFound) {
                try await commands.importTunes(plan(newTunes(["A"]), list: choice))
            }
        }

        #expect(try await store.read { db in try Tune.fetchCount(db) } == 0)
        #expect(try await store.read { db in try UserTune.fetchCount(db) } == 0)
        #expect(try await store.pendingChanges(limit: 50).count == queuedBefore)
    }

    @Test func rollsBackTunesWhenTheNewListNameIsBlank() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        await #expect(throws: CommandError.listNameRequired) {
            try await commands.importTunes(plan(newTunes(["A", "B"]), list: .new(name: "   ")))
        }

        #expect(try await store.read { db in try Tune.fetchCount(db) } == 0)
        #expect(try await store.read { db in try UserTune.fetchCount(db) } == 0)
        #expect(try await store.read { db in try TuneList.fetchCount(db) } == 0)
        #expect(try await store.pendingChanges(limit: 50).isEmpty)
    }

    @Test func addsNothingWhenOneTitleIsBlank() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        await #expect(throws: CommandError.tuneTitleRequired) {
            try await commands.importTunes(plan(newTunes(["A", "   "])))
        }

        #expect(try await store.read { db in try Tune.fetchCount(db) } == 0)
        #expect(try await store.read { db in try UserTune.fetchCount(db) } == 0)
        #expect(try await store.pendingChanges(limit: 50).isEmpty)
    }

    @Test func refusesAnEmptyPlan() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        await #expect(throws: CommandError.nothingToImport) {
            try await commands.importTunes(plan([]))
        }
    }
}

struct ImportTextTests {
    private static let text = "Soldier's Joy\nFête"

    private func utf16(_ text: String, littleEndian: Bool) -> Data {
        var data = Data(littleEndian ? [0xFF, 0xFE] : [0xFE, 0xFF])
        for unit in text.utf16 {
            let bytes = littleEndian ? [UInt8(unit & 0xFF), UInt8(unit >> 8)] : [UInt8(unit >> 8), UInt8(unit & 0xFF)]
            data.append(contentsOf: bytes)
        }
        return data
    }

    @Test func readsUTF8() {
        #expect(ImportText.decode(Data(Self.text.utf8)) == Self.text)
    }

    @Test func dropsAUTF8ByteOrderMark() {
        #expect(ImportText.decode(Data([0xEF, 0xBB, 0xBF]) + Data(Self.text.utf8)) == Self.text)
    }

    @Test func readsUTF16LittleEndianByItsByteOrderMark() {
        #expect(ImportText.decode(utf16(Self.text, littleEndian: true)) == Self.text)
    }

    @Test func readsUTF16BigEndianByItsByteOrderMark() {
        #expect(ImportText.decode(utf16(Self.text, littleEndian: false)) == Self.text)
    }

    @Test func decodesBytesThatAreNotUTF8AsReplacementCharacters() {
        #expect(ImportText.decode(Data([0x41, 0xFF, 0x42])) == "A\u{FFFD}B")
    }

    @Test func endsAnOddLengthUTF16FileWithAReplacementCharacter() {
        #expect(ImportText.decode(utf16("A", littleEndian: true) + Data([0x42])) == "A\u{FFFD}")
        #expect(ImportText.decode(utf16("A", littleEndian: false) + Data([0x42])) == "A\u{FFFD}")
    }

    @Test func readsAnEmptyFileOrOneWithOnlyAByteOrderMarkAsNoText() {
        for bytes: [UInt8] in [[], [0xEF, 0xBB, 0xBF], [0xFF, 0xFE], [0xFE, 0xFF]] {
            #expect(ImportText.decode(Data(bytes)) == "")
        }
    }
}
