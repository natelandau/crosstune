import CrosstuneAPI
import Foundation
import HTTPTypes
import Testing

@testable import CrosstuneSync

@Suite struct PublicSearchTests {
    private static let installID = "6F1D3C52-9B0A-4E55-8E8B-1A2B3C4D5E6F"
    private static let noGroups = #"{"groups": []}"#

    private func publicSearch(_ transport: RecordingTransport) -> PublicSearch {
        PublicSearch(
            client: .crosstunePublic(
                origin: URL(string: "https://api.example.test")!, clientVersion: "9.9", transport: transport),
            installID: { Self.installID })
    }

    @Test func sendsTheInstallIDAndClientHeadersWithNoToken() async throws {
        let transport = RecordingTransport(body: Self.noGroups)

        let outcome = await publicSearch(transport).search("Soldier's Joy", ["tidal"], "IE")

        #expect(outcome == .ok([]))
        let sent = try #require(transport.requests.first).request
        #expect(sent.path == "/v1/public/links/search")
        #expect(sent.headerFields[HTTPField.Name("X-Install-ID")!] == Self.installID)
        #expect(sent.headerFields[HTTPField.Name("X-Client-Version")!] == "9.9")
        #expect(sent.headerFields[HTTPField.Name("X-Client-Platform")!] != nil)
        #expect(sent.headerFields[.authorization] == nil)
    }

    @Test(arguments: [
        (HTTPResponse.Status.internalServerError, RecordingSearchOutcome.failed),
        (.unprocessableContent, .failed),
    ])
    func mapsAFailedAnswerToTheFailedOutcome(status: HTTPResponse.Status, outcome: RecordingSearchOutcome) async {
        let transport = RecordingTransport(
            status: status, body: #"{"type": "about:blank", "title": "x", "status": 500, "detail": "x"}"#)

        #expect(await publicSearch(transport).search("x", ["tidal"], "US") == outcome)
    }

    @Test(arguments: [("7", 7), (nil, SyncEngine.defaultRetryAfterSeconds)])
    func mapsARateLimitToTheWaitItNames(header: String?, seconds: Int) async {
        var headers = HTTPFields()
        if let header { headers[.retryAfter] = header }
        let transport = RecordingTransport(
            status: .tooManyRequests, body: #"{"type": "about:blank", "title": "x", "status": 429, "detail": "x"}"#,
            headers: headers)

        #expect(await publicSearch(transport).search("x", ["tidal"], "US") == .rateLimited(retryAfter: seconds))
    }

    @Test func mapsALostConnectionToOffline() async {
        let transport = RecordingTransport(failure: URLError(.notConnectedToInternet))

        #expect(await publicSearch(transport).search("x", ["tidal"], "US") == .offline)
    }

    @Test func keepsOneInstallIDAcrossCalls() throws {
        let suiteName = "PublicSearchTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = PublicSearch.installID(in: defaults)

        #expect(UUID(uuidString: first) != nil)
        #expect(PublicSearch.installID(in: defaults) == first)
        #expect(defaults.string(forKey: PublicSearch.installIDKey) == first)
    }
}
