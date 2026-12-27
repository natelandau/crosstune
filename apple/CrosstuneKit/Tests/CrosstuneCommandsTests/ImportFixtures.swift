import CrosstuneCommands
import CrosstuneStore
import Foundation

/// The bytes of a file in `fixtures/import`.
func importFile(_ path: String) throws -> Data {
    let url = URL(filePath: #filePath)
        .deletingLastPathComponent()  // CrosstuneCommandsTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // CrosstuneKit
        .deletingLastPathComponent()  // apple
        .deletingLastPathComponent()  // repository root
        .appending(path: "fixtures/import/\(path)")
    return try Data(contentsOf: url)
}

/// The cases of a file in `fixtures/import`, which the web client passes too.
func importCases<Case: Decodable>(_ file: String) -> [Case] {
    do {
        let cases = try JSONDecoder().decode([Case].self, from: importFile(file))
        precondition(!cases.isEmpty, "\(file) holds no cases")
        return cases
    } catch {
        preconditionFailure("\(file) did not load: \(error)")
    }
}

/// A tune as the shared cases write it. A field that is left out is empty.
struct ImportCaseTune: Decodable, Sendable {
    let id: String?
    let title: String
    let included: Bool?
    let archived: Bool?
    let alternateTitles: [String]?
    let key: String?
    let modes: [String]?
    /// A text for each instrument in a row, and the stored entries in a catalog tune.
    let tunings: JSONObject?
    let capos: [String: Int64]?
    let tuning: String?
    let status: String?
    let genre: String?
    let tuneType: String?
    let timeSignature: String?
    let partStructure: String?
    let composerNames: [String]?
    let learnedFromNames: [String]?
    let learnedOn: String?
    let notes: String?
    let performer: String?
    let links: [String]?
    let notImported: [String]?

    enum CodingKeys: String, CodingKey {
        case id, title, included, archived, key, modes, tunings, capos, tuning, status, genre, notes, performer, links
        case alternateTitles = "alternate_titles"
        case tuneType = "tune_type"
        case timeSignature = "time_signature"
        case partStructure = "part_structure"
        case composerNames = "composer_names"
        case learnedFromNames = "learned_from_names"
        case learnedOn = "learned_on"
        case notImported = "not_imported"
    }

    var foundTune: FoundTune {
        FoundTune(
            title: title, alternateTitles: alternateTitles ?? [], key: key, modes: modes ?? [],
            tunings: (tunings ?? [:]).compactMapValues { if case .string(let text) = $0 { text } else { nil } },
            capos: capos ?? [:], looseTuning: tuning, status: status, genre: genre, tuneType: tuneType,
            timeSignature: timeSignature,
            partStructure: partStructure, composerNames: composerNames ?? [],
            learnedFromNames: learnedFromNames ?? [], learnedOn: learnedOn, notes: notes, performer: performer,
            links: (links ?? []).map { FoundLink(url: $0) }, notImported: notImported ?? [])
    }

    var catalogTune: CatalogTune {
        let time = Timestamp.now
        let id = id ?? "tune"
        var tune = Tune(
            id: "tune-of-\(id)", createdAt: time, title: title, alternateTitles: alternateTitles ?? [], genre: genre,
            tuneType: tuneType, key: key, modes: modes ?? [], timeSignature: timeSignature,
            partStructure: partStructure, tunings: tunings ?? [:])
        tune.setComposerNames(composerNames ?? [])
        var userTune = UserTune(
            id: id, createdAt: time, tuneID: tune.id, status: status ?? "known", learnedOn: learnedOn, notes: notes,
            archivedAt: archived == true ? time : nil)
        userTune.setLearnedFromNames(learnedFromNames ?? [])
        return CatalogTune(tune: tune, userTune: userTune)
    }
}
