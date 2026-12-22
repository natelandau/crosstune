import CrosstuneStore
import Foundation
import Testing

@testable import CrosstuneExport

/// The golden fixture both clients build from, so the web and Apple exports stay byte for byte
/// the same.
private let fixtureDirectory = URL(filePath: #filePath)
    .deletingLastPathComponent()  // CrosstuneExportTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // CrosstuneKit
    .deletingLastPathComponent()  // apple
    .deletingLastPathComponent()  // repository root
    .appending(path: "fixtures/export", directoryHint: .isDirectory)

/// The file's exact bytes. String equality is canonical equivalence, which would pass an export
/// whose normalization differs from the fixture's.
private func fixtureBytes(_ name: String) throws -> [UInt8] {
    Array(try Data(contentsOf: fixtureDirectory.appending(path: name)))
}

private struct FixtureError: Error {
    // periphery:ignore - shown when the error is printed
    let message: String
}

private func fixtureInput() throws -> ExportInput {
    let data = try Data(contentsOf: fixtureDirectory.appending(path: "input.json"))
    let root = try JSONDecoder().decode(JSONObject.self, from: data)

    func objects(_ key: String) throws -> [JSONObject] {
        guard case .array(let values) = root[key] ?? .null else { throw FixtureError(message: "no \(key)") }
        return try values.map {
            guard case .object(let object) = $0 else { throw FixtureError(message: "\(key) holds a non-object") }
            return object
        }
    }
    func string(_ object: JSONObject, _ key: String) throws -> String {
        guard case .string(let value) = object[key] ?? .null else { throw FixtureError(message: "no \(key)") }
        return value
    }

    func ids(_ key: String) throws -> [String] {
        guard case .array(let values) = root[key] ?? .null else { throw FixtureError(message: "no \(key)") }
        return values.compactMap { if case .string(let value) = $0 { value } else { nil } }
    }

    guard case .array(let instruments) = root["instruments"] ?? .null,
        let timeZone = TimeZone(identifier: try string(root, "time_zone"))
    else { throw FixtureError(message: "no instruments or time zone") }

    return ExportInput(
        timeZone: timeZone,
        instruments: instruments.compactMap { if case .string(let value) = $0 { value } else { nil } },
        tunes: try objects("tunes").map(Tune.init(wire:)),
        userTunes: try objects("user_tunes").map(UserTune.init(wire:)),
        lists: try objects("lists").map(TuneList.init(wire:)),
        listItems: try objects("list_items").map(ListItem.init(wire:)),
        links: try objects("recording_links").map(RecordingLink.init(wire:)),
        recordings: try objects("recordings").map(Recording.init(wire:)),
        localAudio: try objects("local_files").map {
            LocalAudio(recordingID: try string($0, "recording_id"), fileExtension: try string($0, "extension"))
        },
        scans: try objects("scans").map(ScanRecord.init(wire:)),
        localScans: Set(try ids("local_scans")))
}

private func emptyInput() -> ExportInput {
    ExportInput(
        timeZone: TimeZone(identifier: "America/New_York")!, instruments: [], tunes: [], userTunes: [], lists: [],
        listItems: [], links: [], recordings: [], localAudio: [])
}

private let newYearsDay = Timestamp(iso: "2026-01-01T00:00:00Z")!

private func tune(_ id: String, _ title: String, modes: [String] = [], tunings: JSONObject = [:], deleted: Bool = false)
    -> Tune
{
    Tune(
        id: id, createdAt: newYearsDay, deletedAt: deleted ? Timestamp(iso: "2026-01-02T00:00:00Z") : nil,
        title: title, modes: modes, tunings: tunings)
}

private func userTune(_ id: String, _ tuneID: String, status: String = "known") -> UserTune {
    UserTune(id: id, createdAt: newYearsDay, tuneID: tuneID, status: status)
}

private func recording(_ id: String, tuneID: String? = nil) -> Recording {
    Recording(
        id: id, createdAt: newYearsDay, tuneID: tuneID, source: "microphone",
        addedAt: Timestamp(iso: "2026-01-01T12:00:00Z")!)
}

/// The fields of each tune row, for documents whose rows hold no quoted fields.
private func tuneRows(_ plan: ExportPlan) -> [[String]] {
    let lines = plan.tunesCSV.dropFirst().components(separatedBy: "\r\n")
    return lines.dropFirst().dropLast().map { $0.components(separatedBy: ",") }
}

private func column(_ name: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> Int {
    try #require(tunesHeader.firstIndex(of: name), sourceLocation: sourceLocation)
}

struct DecimalTextTests {
    @Test(arguments: [
        (36.661_234_567, "36.661234567"), (-80.923_912_345, "-80.923912345"), (36, "36"), (-0.0, "0"),
        (0.000_012, "0.000012"), (-1.5e-7, "-0.00000015"), (1e21, "1000000000000000000000"),
    ])
    func writesPlainDecimalDigits(value: Double, text: String) {
        #expect(decimalText(value) == text)
    }
}

struct BuildExportTests {
    @Test func matchesTheGoldenFixtureByteForByte() throws {
        let plan = buildExport(try fixtureInput())
        #expect(Array(plan.tunesCSV.utf8) == (try fixtureBytes("tunes.csv")))
        #expect(Array(plan.listsCSV.utf8) == (try fixtureBytes("lists.csv")))
        #expect(Array(plan.recordingsCSV.utf8) == (try fixtureBytes("recordings.csv")))
        let paths = plan.audio.map(\.path) + plan.scans.map(\.path)
        #expect(Array((paths.joined(separator: "\n") + "\n").utf8) == (try fixtureBytes("paths.txt")))
    }

    @Test func numbersEachTunesLiveOnDeviceScansFromOneInReadingOrder() throws {
        let plan = buildExport(try fixtureInput())
        let id = { (n: Int) in "00000000-0000-4000-8000-000000000\(n)" }
        #expect(plan.scans.map(\.scanID) == [723, 724, 711, 712, 702, 701].map(id))
        #expect(plan.scans.map(\.path).first == "scans/Untitled/1.jpg")
    }

    @Test func leavesOutScansOfATuneThatIsNotExported() {
        var input = emptyInput()
        input.tunes = [tune("t1", "Gone", deleted: true)]
        input.userTunes = [userTune("u1", "t1")]
        input.scans = [
            ScanRecord(id: "p1", tuneID: "t1", width: 1, height: 1),
            ScanRecord(id: "p2", tuneID: "missing", width: 1, height: 1),
        ]
        input.localScans = ["p1", "p2"]
        #expect(buildExport(input).scans.isEmpty)
    }

    @Test func pairsEachExportedPathWithItsRecording() throws {
        let plan = buildExport(try fixtureInput())
        let id = { (n: Int) in "00000000-0000-4000-8000-000000000\(n)" }
        #expect(plan.audio.map(\.recordingID) == [631, 611, 612, 613, 621, 641, 642, 643, 651, 681, 671, 691].map(id))
    }

    @Test func countsARecordingWithoutLocalAudioAsMissing() throws {
        let plan = buildExport(try fixtureInput())
        #expect(plan.totalRecordings - plan.audio.count == 1)
    }

    @Test func writesTheLocationARecordingShowsItsSavedLocationsNameWhileThatIsLive() throws {
        var input = emptyInput()
        func placed(_ id: String, name: String?, placeID: String) -> Recording {
            var placed = recording(id)
            placed.placeName = name
            placed.placeLat = 36.66
            placed.placeLon = -80.92
            placed.placeID = placeID
            return placed
        }
        input.recordings = [
            placed("linked", name: "1 Main St", placeID: "p1"),
            placed("gone", name: "1 Main St", placeID: "p2"),
            placed("unnamed", name: nil, placeID: "p1"),
        ]
        input.places = [
            SavedPlace(id: "p1", createdAt: newYearsDay, name: "Town Hall", lat: 36.66, lon: -80.92),
            SavedPlace(
                id: "p2", createdAt: newYearsDay, deletedAt: Timestamp(iso: "2026-02-01T00:00:00Z"), name: "Old barn",
                lat: 0, lon: 0),
        ]
        let place = try #require(recordingsHeader.firstIndex(of: "place"))
        let lines = buildExport(input).recordingsCSV.dropFirst().components(separatedBy: "\r\n")
        let names = lines.dropFirst().dropLast().map { $0.components(separatedBy: ",")[place] }
        #expect(names.sorted() == ["1 Main St", "Town Hall", "Town Hall"])
    }

    @Test func anEmptyAccountGivesHeadersOnlyAndNoAudio() {
        let plan = buildExport(emptyInput())
        #expect(plan.tunesCSV == csvDocument([tunesHeader]))
        #expect(plan.listsCSV == csvDocument([listsHeader]))
        #expect(plan.recordingsCSV == csvDocument([recordingsHeader]))
        #expect(plan.audio.isEmpty)
        #expect(plan.totalRecordings == 0)
    }

    @Test func writesAStatusOrModeThisClientDoesNotKnowAsStored() throws {
        var input = emptyInput()
        input.tunes = [tune("t1", "Reel", modes: ["lydian", "major"])]
        input.userTunes = [userTune("u1", "t1", status: "retired")]
        let row = tuneRows(buildExport(input))[0]
        #expect(try row[column("status")] == "retired")
        #expect(try row[column("modes")] == "A: lydian; B: Major")
    }

    @Test func lettersPartsPastZAsJavaScriptDoes() throws {
        var input = emptyInput()
        input.tunes = [tune("t1", "Reel", modes: Array(repeating: "major", count: 200))]
        input.userTunes = [userTune("u1", "t1")]
        let modes = try tuneRows(buildExport(input))[0][column("modes")].components(separatedBy: "; ")
        #expect(modes.first == "A: Major")
        #expect(modes[26] == "[: Major")
        #expect(modes[199] == "\u{108}: Major")
    }

    @Test func namesAFileWithAnEmptyExtensionAsAudio() {
        var input = emptyInput()
        input.recordings = [recording("r1")]
        input.localAudio = [LocalAudio(recordingID: "r1", fileExtension: "")]
        #expect(buildExport(input).audio.map(\.path) == ["recordings/Unfiled/2026-01-01.audio"])
    }

    @Test func writesEveryStoredTuningWhenNoInstrumentsAreSet() throws {
        var input = emptyInput()
        input.tunes = [
            tune(
                "t1", "Reel",
                tunings: [
                    "guitar": .object(["tuning": .string("DADGAD")]),
                    "violin": .object(["tuning": .string("AEAE")]),
                ])
        ]
        input.userTunes = [userTune("u1", "t1")]
        #expect(try tuneRows(buildExport(input))[0][column("tunings")] == "Violin: AEAE; Guitar: DADGAD")
    }

    @Test func writesEveryStoredTuningWhenNoInstrumentSetIsKnown() throws {
        var input = emptyInput()
        input.instruments = ["harp", "hurdy_gurdy"]
        input.tunes = [tune("t1", "Reel", tunings: ["guitar": .object(["tuning": .string("DADGAD")])])]
        input.userTunes = [userTune("u1", "t1")]
        #expect(try tuneRows(buildExport(input))[0][column("tunings")] == "Guitar: DADGAD")
    }

    @Test func namesTheOnlyBanjoTheAccountPlaysByItsShortName() throws {
        let tunings: JSONObject = ["five_string_banjo": .object(["tuning": .string("Sawmill (gDGCD)")])]
        var input = emptyInput()
        input.instruments = ["violin", "five_string_banjo"]
        input.tunes = [tune("t1", "Reel", tunings: tunings)]
        input.userTunes = [userTune("u1", "t1")]
        var tuned = recording("r1")
        tuned.tunings = tunings
        input.recordings = [tuned]
        let plan = buildExport(input)
        #expect(try tuneRows(plan)[0][column("tunings")] == "Banjo: Sawmill (gDGCD)")
        #expect(plan.recordingsCSV.contains("Banjo: Sawmill (gDGCD)"))
        #expect(!plan.recordingsCSV.contains("String Banjo"))
    }

    @Test func ordersTunesWithEqualTitlesAndDatesByUserTuneIDCodeUnits() {
        var input = emptyInput()
        input.tunes = [tune("t1", "reel"), tune("t2", "Reel")]
        input.userTunes = [userTune("b", "t1"), userTune("B", "t2")]
        #expect(tuneRows(buildExport(input)).map { $0[0] } == ["Reel", "reel"])
    }

    @Test func breaksATieByUTF16CodeUnitsNotUnicodeScalars() {
        // U+1F600 sorts before U+FF5E by UTF-16 code unit (0xD83D < 0xFF5E) but after it by scalar.
        var input = emptyInput()
        input.tunes = [tune("t1", "reel"), tune("t2", "Reel")]
        input.userTunes = [userTune("\u{1F600}", "t1"), userTune("\u{FF5E}", "t2")]
        #expect(tuneRows(buildExport(input)).map { $0[0] } == ["reel", "Reel"])
    }

    @Test func leavesOutAUserTuneWhoseTuneIsDeletedOrMissing() {
        var input = emptyInput()
        input.tunes = [tune("t1", "Gone", deleted: true)]
        input.userTunes = [userTune("u1", "t1"), userTune("u2", "missing")]
        input.recordings = [recording("r1", tuneID: "t1")]
        input.localAudio = [LocalAudio(recordingID: "r1", fileExtension: "m4a")]
        let plan = buildExport(input)
        #expect(plan.tunesCSV == csvDocument([tunesHeader]))
        #expect(plan.audio.map(\.path) == ["recordings/Unfiled/2026-01-01.m4a"])
    }

    @Test func givesATuneTitledUnfiledItsOwnFolder() {
        var input = emptyInput()
        input.tunes = [tune("t1", "Unfiled")]
        input.userTunes = [userTune("u1", "t1")]
        input.recordings = [recording("r1", tuneID: "t1"), recording("r2")]
        input.localAudio = [
            LocalAudio(recordingID: "r1", fileExtension: "m4a"), LocalAudio(recordingID: "r2", fileExtension: "m4a"),
        ]
        #expect(
            buildExport(input).audio.map(\.path) == [
                "recordings/Unfiled (2)/2026-01-01.m4a", "recordings/Unfiled/2026-01-01.m4a",
            ])
    }

    @Test(
        arguments: [
            ("recording.M4A", "m4a"),
            ("recording.wav", "wav"),
            ("recording", "audio"),
            (nil, "audio"),
        ] as [(String?, String)])
    func readsTheExtensionFromTheStoredFileName(fileName: String?, fileExtension: String) {
        #expect(LocalAudio(recordingID: "r1", fileName: fileName).fileExtension == fileExtension)
    }
}
