import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

private struct Input: Decodable, Sendable {
    let url: String
    let body: JSONValue?
    let bodyFile: String?

    enum CodingKeys: String, CodingKey {
        case url, body
        case bodyFile = "body_file"
    }
}

private struct Request: Decodable, Sendable, Equatable {
    let url: String
    let params: [String: String]
    let kind: String
}

private struct Expected: Decodable, Sendable, Equatable {
    let request: Request?
    let title: String?
    let trackTitle: String?
    let performer: String?
    let artworkURL: String?
    let providerRef: String?
    let key: String?
    let mode: String?
    /// Nil only as decoded from a case that leaves it out, which expects no tunings.
    var tunings: JSONObject?

    enum CodingKeys: String, CodingKey {
        case request, title, performer, key, mode, tunings
        case trackTitle = "track_title"
        case artworkURL = "artwork_url"
        case providerRef = "provider_ref"
    }
}

/// Reads fixtures/link-metadata, which the API's link lookup also reads.
@Suite struct SharedLinkMetadataCases {
    fileprivate static let cases: [SharedCase<Input, Expected>] = SharedCases.loadOrTrap(
        "link-metadata", platform: .apple, minimum: 40)

    @Test(arguments: cases)
    fileprivate func readsLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) throws {
        let link = unresolvedLink(sharedCase.input.url)
        let request = metadataRequest(for: link)
        let body = try Self.body(sharedCase.input)
        let read = body.map { (try? readMetadata(link, body: $0)) ?? link } ?? link

        let actual = Expected(
            request: request.map {
                Request(url: $0.url.absoluteString, params: $0.params, kind: $0.kind.rawValue)
            },
            title: read.title, trackTitle: read.trackTitle, performer: read.performer, artworkURL: read.artworkURL,
            providerRef: read.providerRef, key: read.key, mode: read.mode, tunings: read.tunings)
        var expected = sharedCase.expected
        expected.tunings = expected.tunings ?? [:]
        #expect(actual == expected)
    }

    private static func body(_ input: Input) throws -> MetadataBody? {
        if let file = input.bodyFile {
            let page = SharedCases.root.appending(path: "link-metadata/pages/\(file)")
            return .page(try String(contentsOf: page, encoding: .utf8))
        }
        switch input.body {
        case nil, .null?: return nil
        case .string(let text)?: return .page(text)
        case let json?: return .json(json)
        }
    }
}
