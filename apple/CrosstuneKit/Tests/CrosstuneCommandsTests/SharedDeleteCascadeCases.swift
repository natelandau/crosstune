import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

private struct Input: Decodable, Sendable {
    struct Target: Decodable, Sendable {
        let table: String
        let id: String
        /// Whether a tune delete also deletes the tune's recordings. Absent means false.
        let deleteRecordings: Bool?

        enum CodingKeys: String, CodingKey {
            case table, id
            case deleteRecordings = "delete_recordings"
        }
    }

    let local: SyncCaseLocalState
    let delete: Target
    let at: String
}

private struct Expected: Decodable, Sendable {
    let local: SyncCaseLocalState
}

private struct UnknownDeleteTable: Error, CustomStringConvertible {
    let table: String
    var description: String { "delete.table must be tunes, lists, or recordings, got \(table)" }
}

/// Reads fixtures/delete-cascade, which the web client's delete commands also read. Each delete
/// runs through the command the app calls for its table.
@Suite struct SharedDeleteCascadeCases {
    fileprivate static let cases: [SharedCase<Input, Expected>] = SharedCases.loadOrTrap(
        "delete-cascade", platform: .apple, minimum: 3)

    @Test(arguments: cases)
    fileprivate func deletesLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let input = sharedCase.input
        let expected = sharedCase.expected
        let at = try #require(Timestamp(iso: input.at), "at \(input.at)")
        try await store.write { writer in
            try SyncCaseDatabase.seed(input.local, in: writer)
            switch input.delete.table {
            case SyncTable.tunes.rawValue:
                try writer.deleteTune(
                    input.delete.id, deleteRecordings: input.delete.deleteRecordings ?? false, at: at)
            case SyncTable.lists.rawValue: try writer.deleteList(input.delete.id, at: at)
            case SyncTable.recordings.rawValue: try writer.deleteRecording(input.delete.id, at: at)
            default: throw UnknownDeleteTable(table: input.delete.table)
            }
            try SyncCaseDatabase.expectMatches(expected.local, in: writer)
        }
    }
}
