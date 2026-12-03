import CrosstuneAPI
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneSync

struct RevivalPullCaseInput: Decodable, Sendable {
    let local: SyncCaseLocalState
    let pages: [SyncCasePage]
}

struct RevivalPushCaseInput: Decodable, Sendable {
    let local: SyncCaseLocalState
    let sent: [SharedCaseOutboxEntry]
    let results: [JSONObject]
    /// The clock reading for every change the results queue.
    let at: String

    /// The results as the API's push response body, for the wire decoder to read.
    func responseBody() throws -> Data {
        try JSONEncoder().encode(["results": results])
    }
}

struct RevivalCaseExpected: Decodable, Sendable {
    let local: SyncCaseLocalState
}

/// Reads fixtures/revival, which the web client's revival also reads. Each pulled page and each
/// push response goes through the same wire decoding and store apply as a live sync.
@Suite struct SharedRevivalCases {
    fileprivate static let pullCases: [SharedCase<RevivalPullCaseInput, RevivalCaseExpected>] =
        SharedCases.loadOrTrap("revival", platform: .apple, minimum: 3, namePrefix: "pull-")
    fileprivate static let pushCases: [SharedCase<RevivalPushCaseInput, RevivalCaseExpected>] =
        SharedCases.loadOrTrap("revival", platform: .apple, minimum: 6, excludingNamePrefix: "pull-")

    @Test(arguments: pullCases)
    fileprivate func pullAppliesLikeTheSharedCase(
        sharedCase: SharedCase<RevivalPullCaseInput, RevivalCaseExpected>
    ) async throws {
        let root = TemporaryRoot()
        var store = try root.open()
        let input = sharedCase.input
        try await store.write { writer in try SyncCaseDatabase.seed(input.local, in: writer) }

        for page in input.pages {
            // Reopen before each page, as after a restart, so a hold kept only in memory fails.
            try store.close()
            store = try CrosstuneStore.open(userID: "user_a", root: root.url)
            let response = try JSONDecoder().decode(
                Components.Schemas.PullResponse.self, from: try page.responseBody())
            let pulled = try WireFormat.pullPage(response)
            try await store.write { writer in
                try writer.applyPullPage(rows: pulled.rows.map { ($0.table, $0.row) }, nextSince: pulled.nextSince)
            }
        }

        let expected = sharedCase.expected.local
        try await store.write { writer in
            try SyncCaseDatabase.expectMatches(expected, in: writer, outboxData: .listedKeys)
        }
    }

    @Test(arguments: pushCases)
    fileprivate func pushResultsApplyLikeTheSharedCase(
        sharedCase: SharedCase<RevivalPushCaseInput, RevivalCaseExpected>
    ) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let input = sharedCase.input
        let at = try #require(Timestamp(iso: input.at), "input.at \(input.at)")
        // The API client reads dates with this transcoder, and a returned row carries typed dates.
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            try APIDateTranscoder().decode(try decoder.singleValueContainer().decode(String.self))
        }
        let response = try decoder.decode(Components.Schemas.PushResponse.self, from: try input.responseBody())
        let results = try WireFormat.pushResults(response)
        try await store.write { writer in
            try SyncCaseDatabase.seed(input.local, in: writer)
            let sent = try input.sent.map { try SharedSyncPushResultsCases.withQueuedSeq($0, db: writer.db) }

            try writer.applyPushResults(sent: sent, results: results, at: at)

            try SyncCaseDatabase.expectMatches(sharedCase.expected.local, in: writer, outboxData: .listedKeys)
        }
    }
}
