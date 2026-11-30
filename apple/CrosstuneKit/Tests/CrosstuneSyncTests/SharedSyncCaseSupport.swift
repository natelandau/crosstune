import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneStore

/// A page of pulled rows as the fixtures/sync-pull and fixtures/sync-events cases state it.
struct SyncCasePage: Decodable, Sendable {
    struct Row: Codable, Sendable {
        let table: String
        let row: JSONObject
    }

    let rows: [Row]
    let nextSince: Int64

    enum CodingKeys: String, CodingKey {
        case rows
        case nextSince = "next_since"
    }

    /// The page as the API's response body, with `has_more` false, for the wire decoder to read.
    func responseBody() throws -> Data {
        struct Body: Encodable {
            let rows: [Row]
            let nextSince: Int64
            let hasMore = false

            enum CodingKeys: String, CodingKey {
                case rows
                case nextSince = "next_since"
                case hasMore = "has_more"
            }
        }
        return try JSONEncoder().encode(Body(rows: rows, nextSince: nextSince))
    }
}

struct SyncPageCaseInput: Decodable, Sendable {
    let local: SyncCaseLocalState
    let page: SyncCasePage
}

struct SyncPageCaseExpected: Decodable, Sendable {
    let local: SyncCaseLocalState
}
