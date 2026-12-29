import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import GRDB
import Testing

@testable import CrosstuneCommands
@testable import CrosstuneUI

@MainActor
struct ReviewSessionTests {
    private let root = TemporaryRoot()
    private let store: CrosstuneStore

    init() throws {
        store = try root.open()
    }

    // MARK: Helpers

    private func play(_ instruments: [String]) async throws {
        try await store.write { writer in
            try writer.put(
                UserSettings(
                    id: settingsID(clerkUserID: store.userID), createdAt: noon, audioQuality: "standard",
                    instruments: instruments), at: noon)
        }
    }

    /// Adds a catalog tune, and gives the ID that a merge names it by.
    @discardableResult
    private func addToCatalog(
        _ title: String, key: String? = nil, learnedFromNames: [String] = [], links: [String] = [],
        isArchived: Bool = false
    ) async throws -> String {
        try await store.write { writer in
            let created = try writer.createTune(
                TuneInput(title: title, key: key),
                userTune: UserTuneInput(status: "known", learnedFromNames: learnedFromNames), at: noon)
            for url in links {
                try writer.addLink(tuneID: created.tuneID, link: LinkSheetModel.input(url, resolved: nil), at: noon)
            }
            if isArchived { try writer.setArchived(created.userTuneID, archived: true, at: noon) }
            return created.userTuneID
        }
    }

    private func review(_ tunes: [FoundTune]) async throws -> ReviewSession {
        let opening = try await store.read { db in try ReviewSession.Opening.read(db, userID: store.userID) }
        return ReviewSession(
            ListRead(tunes: tunes, lineCount: tunes.count), opening: opening, store: store, analytics: .noop)
    }

    private func storedTunes() async throws -> [Tune] {
        try await store.read { db in try Tune.order(Tune.CodingKeys.title, Tune.CodingKeys.key).fetchAll(db) }
    }

    /// The tuning that each row shows for an instrument.
    private func tunings(_ review: ReviewSession, _ instrument: String) -> [String?] {
        review.rows.map { review.tuningChoices.settle($0.tune).tune.tunings[instrument] }
    }

    /// A window that changes size again cancels the task that builds or refreshes the review.
    @Test func aCancelledTaskGivesTheSameReview() async throws {
        try await play(["violin", "mandolin"])
        let first = try await store.read { db in try ReviewSession.Opening.read(db, userID: store.userID) }
        try await addToCatalog("Cluck Old Hen")
        let second = try await store.read { db in try ReviewSession.Opening.read(db, userID: store.userID) }

        func build(isCancelled: Bool) async -> ReviewSession {
            await Task {
                if isCancelled { withUnsafeCurrentTask { $0?.cancel() } }
                let review = ReviewSession(
                    ListRead(tunes: [FoundTune(title: "Lost Girl", looseTuning: "GDAE")], lineCount: 1),
                    opening: first, store: store, analytics: .noop)
                review.answerTunings(.instrument("mandolin"))
                review.refresh(second)
                return review
            }.value
        }
        let expected = await build(isCancelled: false)
        let review = await build(isCancelled: true)
        #expect(expected.tuningQuestion != nil)
        #expect(review.tuningQuestion == expected.tuningQuestion)
        #expect(review.answers == expected.answers)
        #expect(review.outcome.rowsToWrite.map(\.tune) == expected.outcome.rowsToWrite.map(\.tune))
        #expect(review.leftToChoose == expected.leftToChoose)
    }

    // MARK: Same names

    @Test("Add waits for every answer, then merges and adds")
    func addWaitsForEveryAnswerThenMergesAndAdds() async throws {
        let joy = try await addToCatalog("Soldier's Joy")
        let review = try await review([
            FoundTune(title: "soldier's joy", key: "D"), FoundTune(title: "Cluck Old Hen"),
            FoundTune(title: "Cluck Old Hen"),
        ])
        #expect(review.leftToChoose == 2)
        #expect(review.isReadyToAdd == false)

        review.answer(.merge(with: joy), row: "row-0")
        #expect(review.leftToChoose == 1)
        #expect(review.isReadyToAdd == false)
        review.answer(.keepBoth, row: "row-2")
        #expect(review.leftToChoose == 0)
        #expect(review.isReadyToAdd)
        #expect((review.addCount, review.mergeCount) == (2, 1))

        let result = try await review.add()
        #expect((result.added, result.merged) == (2, 1))
        let stored = try await storedTunes()
        #expect(stored.map(\.title) == ["Cluck Old Hen", "Cluck Old Hen", "Soldier's Joy"])
        #expect(stored.last?.key == "D")
    }

    @Test("Merge All leaves a question with two matches open")
    func mergeAllLeavesAQuestionWithTwoMatchesOpen() async throws {
        let joy = try await addToCatalog("Soldier's Joy")
        try await addToCatalog("Cluck Old Hen")
        let second = try await addToCatalog("Cluck Old Hen")
        let review = try await review([FoundTune(title: "Soldier's Joy"), FoundTune(title: "Cluck Old Hen")])

        review.mergeAll()
        #expect(review.questions.map(\.answer) == [.merge(with: joy), nil])
        #expect(review.leftToChoose == 1)
        review.answer(.merge(with: second), row: "row-1")
        #expect(review.mergeCount == 2)
        review.keepBothForAll()
        #expect(review.questions.map(\.answer) == [.keepBoth, .keepBoth])
    }

    @Test(arguments: [(["Tom", "Rachel"], "D · from Tom, Rachel · Known"), ([], "D · Known")])
    func theLineOfACatalogTuneSaysWhoItWasLearnedFrom(names: [String], line: String) async throws {
        try await addToCatalog("Soldier's Joy", key: "D", learnedFromNames: names)
        let review = try await review([FoundTune(title: "Soldier's Joy", key: "D", learnedFromNames: ["Ann"])])
        let question = try #require(review.questions.first)
        let entry = try #require(review.sameNameEntry(question, places: review.rowPlaces))
        #expect(entry.ownLine.text == "D · from Ann")
        #expect(entry.candidateLines.map(\.text) == [line])
    }

    @Test("the tunes that are hard to read are asked about first")
    func theTunesThatAreHardToReadAreAskedAboutFirst() async throws {
        for title in ["Forked Deer", "Lost Girl", "Sally Ann", "Snowdrop"] { try await addToCatalog(title) }
        let review = try await review([
            FoundTune(title: "Forked Deer"), FoundTune(title: "Lost Girl", hardToRead: true),
            FoundTune(title: "Sally Ann"), FoundTune(title: "Snowdrop", hardToRead: true),
        ])
        #expect(review.questionsHardToReadFirst.map(\.row) == ["row-1", "row-3", "row-0", "row-2"])
    }

    @Test func onlyARowThatIsHardToReadShowsItsPartOfThePhoto() async throws {
        let review = try await review([
            FoundTune(title: "Lost Gurl", hardToRead: true, page: 2), FoundTune(title: "Sally Ann", page: 2),
        ])
        #expect(review.rows.map { review.shownTune($0).lineToCheck?.page } == [2, nil])
        // The person can still compare the title that they typed.
        review.setTitle("Lost Girl", row: "row-0")
        #expect(review.rows.map { review.shownTune($0).lineToCheck?.page } == [2, nil])
    }

    @Test("an edited title is asked about again")
    func anEditedTitleIsAskedAboutAgain() async throws {
        let joy = try await addToCatalog("Soldier's Joy")
        let review = try await review([FoundTune(title: "Soldier's Joy")])
        review.answer(.merge(with: joy), row: "row-0")

        // Still the name of the same catalog tune.
        review.setTitle("soldier's joy", row: "row-0")
        #expect(review.questions.map(\.answer) == [nil])

        review.answer(.keepBoth, row: "row-0")
        review.setTitle("Sally Goodin", row: "row-0")
        #expect(review.questions.isEmpty)
        #expect(review.isReadyToAdd)
    }

    @Test("an unchecked row asks nothing")
    func anUncheckedRowAsksNothing() async throws {
        try await play(["violin", "mandolin"])
        try await addToCatalog("Soldier's Joy")
        let review = try await review([
            FoundTune(title: "Soldier's Joy", looseTuning: "AEAE"), FoundTune(title: ""),
            FoundTune(title: "Cluck Old Hen"),
        ])
        #expect(review.leftToChoose == 3)
        review.setIncluded(false, row: "row-0")
        review.setIncluded(false, row: "row-1")
        #expect(review.leftToChoose == 0)
        #expect(review.questions.isEmpty)
        #expect(review.tuningQuestion == nil)
        #expect(review.isReadyToAdd)
    }

    @Test func aCheckedRowWithNoTitleKeepsAddWaiting() async throws {
        let review = try await review([FoundTune(title: "Cluck Old Hen"), FoundTune(title: "  ")])
        #expect(review.leftToChoose == 1)
        #expect(review.isReadyToAdd == false)
        review.setTitle("Sally Goodin", row: "row-1")
        #expect(review.isReadyToAdd)
        #expect(review.addCount == 2)
    }

    @Test func aDeletedMergeTargetIsAskedAboutAgain() async throws {
        let joy = try await addToCatalog("Soldier's Joy")
        try await addToCatalog("Soldier's Joy", key: "D")
        let hen = try await addToCatalog("Cluck Old Hen")
        let review = try await review([FoundTune(title: "Soldier's Joy"), FoundTune(title: "Cluck Old Hen")])
        review.answer(.merge(with: joy), row: "row-0")
        review.answer(.merge(with: hen), row: "row-1")
        let tuneID = try #require(try await store.read { db in try UserTune.fetchOne(db, key: joy)?.tuneID })
        try await store.write { writer in try writer.deleteTune(tuneID, deleteRecordings: false, at: noon) }

        await #expect(throws: CommandError.importTargetsGone(rows: ["row-0"])) { _ = try await review.add() }
        #expect(review.questions.map(\.answer) == [nil, .merge(with: hen)])
        // The deleted tune is no longer offered.
        #expect(review.questions.first?.candidates.count == 1)
        #expect(review.isReadyToAdd == false)
    }

    // MARK: A catalog that changes

    private func opening() async throws -> ReviewSession.Opening {
        try await store.read { db in try ReviewSession.Opening.read(db, userID: store.userID) }
    }

    @Test func theReviewFollowsTheCatalog() async throws {
        let review = try await review([FoundTune(title: "Soldier's Joy"), FoundTune(title: "Cluck Old Hen")])
        review.setTitle("Sally Goodin", row: "row-1")
        let following = Task { await review.followStore() }
        defer { following.cancel() }
        #expect(review.isReadyToAdd)

        let joy = try await addToCatalog("Soldier's Joy")
        try await eventually { review.questions.map(\.row) == ["row-0"] }
        #expect(review.isReadyToAdd == false)

        try await store.write { writer in try writer.setArchived(joy, archived: true, at: noon) }
        try await eventually { review.questions.first?.candidates.first?.isArchived == true }

        let tuneID = try #require(try await store.read { db in try UserTune.fetchOne(db, key: joy)?.tuneID })
        try await store.write { writer in
            try writer.updateTune(tuneID, patch: TunePatch(title: .value("Red Haired Boy")), at: noon)
        }
        try await eventually { review.questions.isEmpty }
        #expect(review.rows.map(\.tune.title) == ["Soldier's Joy", "Sally Goodin"])
        #expect(review.isReadyToAdd)
    }

    @Test func theTunesOfTheImportAskNothingAgain() async throws {
        let review = try await review([FoundTune(title: "Soldier's Joy")])
        _ = try await review.add()
        review.storeChanged(try await opening(), followID: review.followID)
        #expect(review.questions.isEmpty)
    }

    @Test func anOlderReadNeverReplacesWhatAFailedAddRead() async throws {
        let review = try await review([FoundTune(title: "Soldier's Joy")])
        let (before, followID) = (try await opening(), review.followID)
        try await addToCatalog("Soldier's Joy")
        await #expect(throws: ReviewSession.ReviewChanged.self) { _ = try await review.add() }
        review.storeChanged(before, followID: followID)
        #expect(review.questions.count == 1)

        // The view follows the store again, which brings what came during the write.
        let following = Task { await review.followStore() }
        defer { following.cancel() }
        try await addToCatalog("Soldier's Joy")
        try await eventually { review.questions.first?.candidates.count == 2 }
    }

    /// When a tune comes, and what the person answered about the row it matches.
    enum LateChange: CaseIterable { case keepBoth, keepBothForAll, merge, anotherRow, justBeforeAdd }

    @Test(arguments: LateChange.allCases)
    func onlyKeepBothIsAskedAgainWhenATuneComes(change: LateChange) async throws {
        try await play(["violin"])
        let joy = try await addToCatalog("Soldier's Joy")
        let review = try await review([
            FoundTune(title: "Cluck Old Hen", tunings: ["mandolin": "GDGD"]), FoundTune(title: "Soldier's Joy"),
        ])
        review.listKey = .new
        switch change {
        case .keepBoth, .anotherRow, .justBeforeAdd: review.answer(.keepBoth, row: "row-1")
        case .keepBothForAll: review.keepBothForAll()
        case .merge: review.answer(.merge(with: joy), row: "row-1")
        }
        #expect(review.isReadyToAdd)

        switch change {
        case .keepBoth, .keepBothForAll, .merge:
            try await addToCatalog("Soldier's Joy")
            review.refresh(try await opening())
        case .anotherRow:
            review.setTitle("Soldier's Joy", row: "row-0")
            // A tune that matches no row.
            try await addToCatalog("Red Haired Boy")
            review.refresh(try await opening())
        case .justBeforeAdd:
            try await addToCatalog("Soldier's Joy")
            await #expect(throws: ReviewSession.ReviewChanged.self) { _ = try await review.add() }
            let stored = try await store.read { db in
                (
                    tunes: try Tune.fetchCount(db), lists: try TuneList.fetchCount(db),
                    instruments: try UserSettings.fetchAll(db).map(\.instruments)
                )
            }
            #expect(stored.tunes == 2)
            #expect(stored.lists == 0)
            #expect(stored.instruments == [["violin"]])
        }

        let question = try #require(review.questions.first { $0.row == "row-1" })
        #expect(question.candidates.count == 2)
        let expected: SameNameAnswer? =
            switch change {
            case .keepBoth, .keepBothForAll, .justBeforeAdd: nil
            case .merge: .merge(with: joy)
            case .anotherRow: .keepBoth
            }
        #expect(question.answer == expected)
        #expect(review.isReadyToAdd == (change == .merge))
    }

    // MARK: What a merge writes

    @Test func aSecondMergeIntoATuneAddsOnlyWhatTheFirstLeft() async throws {
        let joy = try await addToCatalog("Soldier's Joy", links: ["https://example.com/a"], isArchived: true)
        let review = try await review([
            FoundTune(
                title: "Soldier's Joy", key: "D",
                links: [FoundLink(url: "https://example.com/a"), FoundLink(url: "https://example.com/b")]),
            FoundTune(
                title: "Soldier's Joy", key: "D", genre: "Old-time", links: [FoundLink(url: "https://example.com/b")]),
        ])
        review.answer(.merge(with: joy), row: "row-0")
        review.answer(.merge(with: joy), row: "row-1")

        let first = try #require(review.mergeChange(row: "row-0"))
        #expect(first.unarchives)
        #expect(first.added.key == "D")
        #expect(first.added.links.map(\.url) == ["https://example.com/b"])
        let second = try #require(review.mergeChange(row: "row-1"))
        #expect(second.unarchives == false)
        #expect(second.added.key == nil)
        #expect(second.added.genre == "Old-time")
        #expect(second.added.links.isEmpty)
        #expect((review.addCount, review.mergeCount) == (0, 2))
    }

    /// The links of two rows that merge, and whether the tune gets a different one from each.
    nonisolated static let linksOfTwoRows: [(first: [String], second: [String], both: Bool)] = [
        (["https://example.com/a"], ["https://example.com/b"], true),
        (["https://example.com/a"], ["https://example.com/a"], false),
        (["https://example.com/a"], [], false),
        ([], ["https://example.com/b"], false),
    ]

    @Test(arguments: linksOfTwoRows)
    func twoRowsMergeIntoOneTune(first: [String], second: [String], both: Bool) async throws {
        let review = try await review([
            FoundTune(title: "Cluck Old Hen", links: first.map { FoundLink(url: $0) }),
            FoundTune(title: "Cluck Old Hen", key: "A", links: second.map { FoundLink(url: $0) }),
        ])
        review.answer(.merge(with: "row-0"), row: "row-1")
        #expect(review.mergesBothLinks(row: "row-1") == both)
        #expect((review.addCount, review.mergeCount) == (1, 0))
        _ = try await review.add()

        #expect(try await storedTunes().map(\.key) == ["A"])
        let links = try await store.read { db in try RecordingLink.fetchAll(db) }
        #expect(Set(links.map(\.url)) == Set(first + second))
    }

    @Test func theLineUnderMergeNamesWhatTheMergeWrites() async throws {
        try await play(["violin", "mandolin"])
        let joy = try await addToCatalog("Soldier's Joy", key: "D")
        let review = try await review([
            FoundTune(title: "Soldier's Joy", key: "D", looseTuning: "AEAE", genre: "Old-time")
        ])
        func note() throws -> String {
            let question = try #require(review.questions.first)
            return try #require(review.sameNameEntry(question, places: review.rowPlaces)?.note)
        }
        review.answer(.merge(with: joy), row: "row-0")
        let waiting = try note()
        #expect(waiting.contains(TuneFieldLabels.genre))
        #expect(waiting.contains(TuneFieldLabels.key) == false)

        review.answerTunings(.instrument("violin"))
        #expect(try note().contains(TuneFieldLabels.tuning))
        // While the tuning waits, the line must not promise that nothing else changes.
        review.answerTunings(.dontImport)
        #expect(try note().hasPrefix(waiting))
        #expect(try note() != waiting)
    }

    @Test func aRowSaysWhatAddLeavesOutAndWhatItNeeds() async throws {
        let review = try await review([
            FoundTune(title: "Cluck Old Hen", notImported: ["Key H"]), FoundTune(title: " "),
        ])
        func notes(_ place: Int) -> String {
            let row = review.rows[place]
            return FoundTuneText.notes(row, notImported: review.notImported(row), saysHardToRead: true)
        }
        #expect(notes(0).contains("Key H"))
        #expect(notes(1) == TuneFormModel.titleRequired)
        review.setIncluded(false, row: "row-1")
        #expect(notes(1).isEmpty)
    }

    // MARK: Tunings

    nonisolated static let tuningAnswers: [(answer: LooseTuningAnswer, violin: String?, turnedOn: [String])] = [
        (.instrument("violin"), "Cross A (AEAE)", []),
        (.instrument("guitar"), nil, ["guitar"]),
        (.dontImport, nil, []),
    ]

    @Test("one tuning answer fills every row", arguments: tuningAnswers)
    func oneTuningAnswerFillsEveryRow(answer: LooseTuningAnswer, violin: String?, turnedOn: [String]) async throws {
        try await play(["violin", "mandolin"])
        let review = try await review(
            ["A", "B", "C"].map { FoundTune(title: $0, looseTuning: "AEAE") })
        #expect(review.tuningQuestion?.tuneCount == 3)
        #expect(review.leftToChoose == 1)

        review.answerTunings(answer)
        #expect(review.leftToChoose == 0)
        #expect(tunings(review, "violin") == [violin, violin, violin])
        #expect(review.newlyPlayed == turnedOn)
        #expect(review.rows.allSatisfy { review.notImported($0).isEmpty })
        _ = try await review.add()
        #expect(
            try await storedTunes().map { tuningEntry($0.tunings, instrument: "violin").tuning } == [
                violin, violin, violin,
            ])
    }

    @Test func aTuningThatNoInstrumentHasIsAskedAboutToo() async throws {
        try await play(["violin"])
        let review = try await review([FoundTune(title: "A", looseTuning: "XYZQ")])
        #expect(review.tuningQuestion?.instruments.isEmpty == true)
        #expect(review.isReadyToAdd == false)
        review.answerTunings(.instrument("violin"))
        #expect(tunings(review, "violin") == ["XYZQ"])
        #expect(review.isReadyToAdd)
    }

    /// The tunings of a list, and whether two instruments have every one of them.
    nonisolated static let sharedTunings: [(tunings: [String], isShared: Bool)] = [
        (["AEAE"], true),
        (["AEAE", "GDGD"], true),
        (["AEAE", "XYZQ"], false),
        (["XYZQ"], false),
    ]

    @Test(arguments: sharedTunings)
    func instrumentsWithEveryTuningCannotBeToldApart(tunings: [String], isShared: Bool) async throws {
        try await play(["violin", "mandolin"])
        let review = try await review(tunings.map { FoundTune(title: $0, looseTuning: $0) })
        #expect(review.tuningQuestion?.tuneCount == tunings.count)
        let instruments = review.instrumentsWithEveryTuning
        #expect(instruments.contains("violin") == isShared)
        #expect(instruments.contains("mandolin") == isShared)
    }

    /// The instruments a person plays, and the ones whose answer has its full name.
    nonisolated static let banjoPlayers: [(played: [String], fullNames: Set<String>)] = [
        (["five_string_banjo"], ["tenor_banjo"]),
        (["tenor_banjo"], ["five_string_banjo"]),
        (["five_string_banjo", "tenor_banjo"], ["five_string_banjo", "tenor_banjo"]),
        ([], ["five_string_banjo", "tenor_banjo"]),
    ]

    @Test(arguments: banjoPlayers)
    func theOnlyBanjoAPersonPlaysHasItsShortName(played: [String], fullNames: Set<String>) async throws {
        if !played.isEmpty { try await play(played) }
        let review = try await review([FoundTune(title: "A", looseTuning: "XYZQ")])
        let withFullName = ["five_string_banjo", "tenor_banjo"].filter {
            review.name(of: .instrument($0)) == Vocabulary.instrumentLabels[$0]
        }
        #expect(Set(withFullName) == fullNames)
    }

    @Test func anInstrumentChosenWithoutAQuestionCanBeChanged() async throws {
        let review = try await review([
            FoundTune(title: "A", looseTuning: "gDGCD"), FoundTune(title: "B", looseTuning: "gCGCD"),
        ])
        let assumed = try #require(review.assumedTunings.first?.instrument)
        #expect(review.assumedTunings.count == 1)
        #expect(review.newlyPlayed == [assumed])
        #expect(review.isReadyToAdd)

        review.changeInstrument(assumed, to: .instrument("tenor_banjo"))
        #expect(tunings(review, assumed) == [nil, nil])
        #expect(tunings(review, "tenor_banjo") == ["gDGCD", "gCGCD"])
        #expect(review.newlyPlayed == ["tenor_banjo"])
        #expect(review.isEdited)

        review.changeInstrument(assumed, to: .dontImport)
        #expect(tunings(review, "tenor_banjo") == [nil, nil])
        #expect(review.newlyPlayed.isEmpty)

        review.changeInstrument(assumed, to: .instrument(assumed))
        #expect(tunings(review, assumed).compactMap(\.self).count == 2)
    }

    @Test func aTuningThatAMergeLeavesOutTurnsNothingOn() async throws {
        try await play(["violin"])
        let joy = try await store.write { writer in
            try writer.createTune(
                TuneInput(title: "Soldier's Joy", tunings: ["mandolin": .object(["tuning": .string("GDAE")])]),
                userTune: UserTuneInput(status: "known"), at: noon
            ).userTuneID
        }
        let review = try await review([FoundTune(title: "Soldier's Joy", tunings: ["mandolin": "GDGD"])])
        review.answer(.merge(with: joy), row: "row-0")
        #expect(review.newlyPlayed.isEmpty)
        review.answer(.keepBoth, row: "row-0")
        #expect(review.newlyPlayed == ["mandolin"])
    }

    @Test func aTuningEditStaysOnTheInstrumentItWentTo() async throws {
        try await play(["violin", "mandolin"])
        let review = try await review([
            FoundTune(title: "A", looseTuning: "AEAE"), FoundTune(title: "B", looseTuning: "AEAE"),
        ])
        review.answerTunings(.instrument("mandolin"))
        review.setTuning(TuningValues(tuning: "GDGD"), instrument: "mandolin", row: "row-0")
        review.answerTunings(.instrument("violin"))
        #expect(tunings(review, "mandolin") == ["GDGD", nil])
        #expect(tunings(review, "violin") == [nil, "Cross A (AEAE)"])
    }

    @Test func aBlankTuningTurnsNothingOn() async throws {
        try await play(["violin"])
        let review = try await review([FoundTune(title: "A", tunings: ["mandolin": "GDGD"])])
        #expect(review.newlyPlayed == ["mandolin"])
        review.setTuning(TuningValues(tuning: "  "), instrument: "mandolin", row: "row-0")
        #expect(review.newlyPlayed.isEmpty)
    }

    @Test func aTuningFieldStaysWhileItIsEmptied() async throws {
        try await play(["violin"])
        let review = try await review([FoundTune(title: "A", looseTuning: "XYZQ")])
        func shown() throws -> ShownTune { review.shownTune(try #require(review.rows.first)) }
        review.answerTunings(.instrument("mandolin"))
        var fields = TuningFields(try shown())
        #expect(fields.instruments.contains("mandolin"))

        // Takes the question away, and its answer with it.
        fields.set(TuningValues(), instrument: "mandolin", row: "row-0", in: review)
        fields.follow(try shown())
        #expect(review.tuningQuestion == nil)
        #expect(fields.instruments.contains("mandolin"))

        try await play(["violin", "guitar"])
        review.refresh(try await opening())
        fields.follow(try shown())
        #expect(Set(fields.instruments) == ["violin", "guitar", "mandolin"])
    }

    @Test func theFieldOfATuningWithNoInstrumentStaysWhileItIsEmptied() async throws {
        try await play(["violin"])
        let review = try await review([FoundTune(title: "A", looseTuning: "XYZQ")])
        func shown() throws -> ShownTune { review.shownTune(try #require(review.rows.first)) }
        var fields = TuningFields(try shown())
        fields.setLooseTuning("", row: "row-0", in: review)
        try await play(["violin", "guitar"])
        review.refresh(try await opening())
        fields.follow(try shown())
        #expect(fields.showsLooseTuning)
    }

    /// Where an answer sends a tuning that the person edited in the field with no instrument.
    enum TuningAnswer: CaseIterable { case question, changedInstrument, backToTheAssumedInstrument }

    @Test(arguments: TuningAnswer.allCases)
    func theFieldOfATuningWithNoInstrumentClosesForGoodAtAnAnswer(answer: TuningAnswer) async throws {
        // An instrument is assumed only while Settings has none.
        if answer == .question { try await play(["violin"]) }
        let review = try await review([
            FoundTune(title: "A", looseTuning: "XYZQ"),
            FoundTune(title: "B", looseTuning: answer == .question ? "XYZQ" : "gDGCD"),
        ])
        func shown() throws -> ShownTune { review.shownTune(try #require(review.rows.first)) }
        let assumed = review.assumedTunings.first?.instrument ?? ""
        #expect(assumed.isEmpty == (answer == .question))
        if answer == .backToTheAssumedInstrument { review.changeInstrument(assumed, to: .dontImport) }
        var fields = TuningFields(try shown())
        fields.setLooseTuning(answer == .question ? "" : "gDGCD", row: "row-0", in: review)
        fields.follow(try shown())
        #expect(fields.showsLooseTuning)

        switch answer {
        case .question: review.answerTunings(.instrument("mandolin"))
        case .changedInstrument: review.changeInstrument(assumed, to: .dontImport)
        case .backToTheAssumedInstrument: review.changeInstrument(assumed, to: .instrument(assumed))
        }
        fields.follow(try shown())
        #expect(fields.showsLooseTuning == false)

        // Takes the question away, and its answer with it.
        review.setIncluded(false, row: "row-1")
        fields.follow(try shown())
        #expect(fields.showsLooseTuning == false)
    }

    @Test func theTuningFieldsFollowAnAnswer() async throws {
        try await play(["violin"])
        let review = try await review([FoundTune(title: "A", looseTuning: "XYZQ")])
        func shown() throws -> ShownTune { review.shownTune(try #require(review.rows.first)) }
        var fields = TuningFields(try shown())
        #expect(fields.showsLooseTuning)
        review.answerTunings(.instrument("mandolin"))
        fields.follow(try shown())
        #expect(fields.showsLooseTuning == false)
        #expect(fields.instruments.contains("mandolin"))
    }

    // MARK: Every tune

    @Test func rowsWithOneNameAreToldApart() async throws {
        let review = try await review(["Cluck Old Hen", "cluck old hen", "Sally Goodin"].map { FoundTune(title: $0) })
        // A screen reader says no difference between capital and small letters.
        #expect(Set(review.names.values.map { $0.row.lowercased() }).count == 3)
        #expect(Set(review.names.values.map(\.titleField)).count == 3)
        #expect(review.names["row-2"]?.row == "Sally Goodin")
    }

    @Test func aStatusForAllIsSetOnEveryRow() async throws {
        let review = try await review([FoundTune(title: "A", status: "known"), FoundTune(title: "B")])
        #expect(review.sharedStatus == nil)
        review.setStatusForAll("learning")
        #expect(review.sharedStatus == "learning")
        _ = try await review.add()
        let statuses = try await store.read { db in try UserTune.fetchAll(db).map(\.status) }
        #expect(statuses == ["learning", "learning"])
    }
}
