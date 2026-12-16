import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import Testing

@testable import CrosstuneCommands

private func at(_ day: Int) -> Timestamp { Timestamp(milliseconds: Int64(day) * 86_400_000) }

private func recording(_ id: String, players: [String], day: Int, deleted: Bool = false) -> Recording {
    Recording(
        id: id, createdAt: at(day), updatedAt: at(day), deletedAt: deleted ? at(day) : nil, tuneID: nil,
        source: "microphone", addedAt: at(day), playerNames: players)
}

struct NameIndexTests {
    private let recordings = [
        recording("r1", players: ["Tommy Jarrell", "Sam Tomlin"], day: 1),
        recording("r2", players: ["tommy jarrell"], day: 5),
        recording("r3", players: ["Gone Player"], day: 9, deleted: true),
    ]

    @Test func groupsNamesByFoldAndCountsRecordings() {
        let index = NameIndex.build(recordings: recordings, tunes: [], userTunes: [])
        let jarrell = index.first { Names.same($0.name, "Tommy Jarrell") }

        #expect(index.count == 2)
        #expect(jarrell?.recordings == 2)
        #expect(jarrell?.lastUsedAt == at(5).date)
    }

    @Test func readsTheStoredListsNotTheText() {
        let band = Recording(
            id: "r9", tuneID: nil, source: "microphone", players: "Simon and Garfunkel",
            playerNames: ["Simon and Garfunkel"])

        let index = NameIndex.build(recordings: [band], tunes: [], userTunes: [])

        #expect(index.map(\.name) == ["Simon and Garfunkel"])
    }

    @Test func ignoresDeletedRows() {
        let index = NameIndex.build(recordings: recordings, tunes: [], userTunes: [])

        #expect(!index.contains { $0.name == "Gone Player" })
    }

    @Test func countsATuneOnceForComposerAndLearnedFrom() {
        let tune = Tune(id: "t1", createdAt: at(2), title: "Tune", composerNames: ["Ed Haley"])
        let userTune = UserTune(
            id: "u1", createdAt: at(3), tuneID: "t1", status: "known", learnedFromNames: ["ed haley"])

        let index = NameIndex.build(recordings: [], tunes: [tune], userTunes: [userTune])

        #expect(index.count == 1)
        #expect(index[0].tunes == 1)
        #expect(index[0].lastUsedAt == at(3).date)
    }

    @Test func matchesAWordStartAndListsNameStartsFirst() {
        let index = NameIndex.build(recordings: recordings, tunes: [], userTunes: [])

        #expect(NameIndex.matches(index, query: "jar", excluding: []).map(\.name) == ["Tommy Jarrell"])
        #expect(NameIndex.matches(index, query: "tom", excluding: []).map(\.name) == ["Tommy Jarrell", "Sam Tomlin"])
        #expect(NameIndex.matches(index, query: "tom", excluding: ["TOMMY jarrell"]).map(\.name) == ["Sam Tomlin"])
    }

    /// A query of several words matches from any word start on, so the person can type a name
    /// from its middle word.
    @Test(arguments: [
        ("tommy jarrell", ["Tommy Jarrell Smith"]),
        ("  Tommy   JARRELL ", ["Tommy Jarrell Smith"]),
        ("jarrell", ["Tommy Jarrell Smith"]),
        ("jarrell smith", ["Tommy Jarrell Smith"]),
        ("arrell", []),
        ("tommy smith", []),
    ])
    func matchesAQueryOfSeveralWordsFromAnyWordStart(query: String, expected: [String]) {
        let index = NameIndex.build(
            recordings: [Recording(id: "r1", tuneID: nil, source: "microphone", playerNames: ["Tommy Jarrell Smith"])],
            tunes: [], userTunes: [])

        #expect(NameIndex.matches(index, query: query, excluding: []).map(\.name) == expected)
    }

    @Test func returnsTheNewestNamesWithoutExcludedOnes() {
        let index = NameIndex.build(recordings: recordings, tunes: [], userTunes: [])

        #expect(NameIndex.recent(index, excluding: [], limit: 1).map(\.name) == ["Tommy Jarrell"])
        #expect(NameIndex.recent(index, excluding: ["Tommy Jarrell"], limit: 5).map(\.name) == ["Sam Tomlin"])
    }

    @Test func listsEveryNameAToZ() {
        let index = NameIndex.build(recordings: recordings, tunes: [], userTunes: [])

        #expect(NameIndex.all(index, excluding: []).map(\.name) == ["Sam Tomlin", "Tommy Jarrell"])
    }
}
