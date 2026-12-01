import CrosstuneAPI
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization
import Testing

@testable import CrosstuneSync

/// Answers every request with one status and body, recording what the client sent.
final class RecordingTransport: ClientTransport {
    private let sent = Mutex<[(request: HTTPRequest, body: Data?)]>([])
    let status: HTTPResponse.Status
    let body: String
    let failure: (any Error & Sendable)?
    let headers: HTTPFields
    /// Never answers, until the request is cancelled.
    let stall: Bool

    init(
        status: HTTPResponse.Status = .ok, body: String = "{}", failure: (any Error & Sendable)? = nil,
        headers: HTTPFields = [:], stall: Bool = false
    ) {
        self.status = status
        self.body = body
        self.failure = failure
        self.headers = headers
        self.stall = stall
    }

    var requests: [(request: HTTPRequest, body: Data?)] { sent.withLock { $0 } }

    func send(
        _ request: HTTPRequest, body requestBody: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var data: Data?
        if let requestBody { data = try await Data(collecting: requestBody, upTo: 1_000_000) }
        let captured = data
        sent.withLock { $0.append((request, captured)) }
        if let failure { throw failure }
        if stall { try await Task.sleep(for: .seconds(3600)) }
        var response = HTTPResponse(status: status, headerFields: headers)
        response.headerFields[.contentType] = status == .ok ? "application/json" : "application/problem+json"
        return (response, HTTPBody(body))
    }
}

private func json(_ data: Data?, sourceLocation: SourceLocation = #_sourceLocation) throws -> JSONObject {
    try JSONDecoder().decode(JSONObject.self, from: try #require(data, sourceLocation: sourceLocation))
}

@Suite(.timeLimit(.minutes(1))) struct LiveSyncAPITests {
    /// The server reads an empty list as a client that deleted no rows with the tune, and a
    /// missing one as a client that names none, which deletes every recording under it.
    @Test func sendsAnEmptyCascadedList() async throws {
        let transport = RecordingTransport(
            body: """
                {"results": [{"table": "tunes", "id": "t1", "status": "invalid", "reason": "not found"}]}
                """)
        let updatedAt = try #require(Timestamp(iso: "2026-09-25T12:00:00.007Z"))

        _ = try await liveSyncAPI(transport).push([
            Change(table: .tunes, op: .delete, id: "t1", updatedAt: updatedAt, data: nil, cascaded: [])
        ])

        let sent = try json(transport.requests.first?.body)
        guard case .array(let changes) = sent["changes"], case .object(let change) = changes.first else {
            Issue.record("unexpected request body: \(sent)")
            return
        }
        #expect(change["cascaded"] == .array([]))
    }

    @Test func sendsChangesAndReadsTheServersRows() async throws {
        let transport = RecordingTransport(
            body: """
                {"results": [
                  {"table": "tunes", "id": "t1", "status": "stale", "reason": null, "row": {
                    "id": "t1", "created_at": "2026-09-20T18:04:11Z",
                    "updated_at": "2026-09-21T02:15:40.123999Z", "deleted_at": null, "server_seq": 9,
                    "owner_user_id": "u", "title": "Theirs", "modes": [], "field_added_later": 3
                  }},
                  {"table": "user_tunes", "id": "ut1", "status": "invalid", "reason": "not found"}
                ]}
                """)
        let updatedAt = try #require(Timestamp(iso: "2026-09-25T12:00:00.007Z"))

        let results = try await liveSyncAPI(transport).push([
            Change(
                table: .tunes, op: .upsert, id: "t1", updatedAt: updatedAt, data: ["title": .string("Mine")],
                isRevivalResend: true),
            Change(
                table: .userTunes, op: .delete, id: "ut1", updatedAt: updatedAt, data: nil,
                cascaded: [RowRef(table: .listItems, id: "i1")]),
        ])

        let sent = try json(transport.requests.first?.body)
        guard case .array(let changes) = sent["changes"], case .object(let first) = changes.first,
            case .object(let second) = changes.last
        else {
            Issue.record("unexpected request body: \(sent)")
            return
        }
        #expect(first["table"] == .string("tunes"))
        #expect(first["op"] == .string("upsert"))
        #expect(first["updated_at"] == .string("2026-09-25T12:00:00.007Z"))
        #expect(first["data"] == .object(["title": .string("Mine")]))
        #expect(second["op"] == .string("delete"))
        #expect(second["data"] == nil)
        #expect(first["cascaded"] == nil)
        #expect(second["cascaded"] == .array([.object(["table": .string("list_items"), "id": .string("i1")])]))
        #expect(first["resent"] == .bool(true))
        #expect(second["resent"] == nil)

        #expect(results.map(\.status) == [.stale, .invalid])
        #expect(results[1].reason == "not found")
        let row = try #require(results[0].row)
        #expect(row["updated_at"] == .string("2026-09-21T02:15:40.123Z"))
        #expect(row["field_added_later"] == .integer(3))
        let tune = try Tune(wire: row)
        #expect(tune.title == "Theirs")
        #expect(tune.extra["field_added_later"] == .integer(3))
    }

    @Test func readsAPullPage() async throws {
        let transport = RecordingTransport(
            body: """
                {"rows": [
                  {"table": "lists", "row": {
                    "id": "l1", "created_at": "2026-09-19T21:30:00Z", "updated_at": "2026-09-19T21:30:00Z",
                    "deleted_at": null, "server_seq": 42, "user_id": "u", "name": "Thursday jam", "position": 0
                  }}
                ], "next_since": 42, "has_more": true}
                """)

        let page = try await liveSyncAPI(transport).pull(since: 7)

        #expect(transport.requests.first?.request.path == "/v1/sync/pull?since=7")
        #expect(page.nextSince == 42)
        #expect(page.hasMore)
        #expect(page.rows.map(\.table) == [.lists])
        let list = try TuneList(wire: try #require(page.rows.first?.row))
        #expect(list.name == "Thursday jam")
        #expect(list.updatedAt == Timestamp(iso: "2026-09-19T21:30:00Z"))
    }

    @Test func keepsEntitlementsAndSkipsPulledRowsFromTablesThisBuildDoesNotStore() async throws {
        let transport = RecordingTransport(
            body: """
                {"rows": [
                  {"table": "entitlements", "row": {
                    "id": "e1", "created_at": "2026-09-19T21:30:00Z", "updated_at": "2026-09-19T21:30:00Z",
                    "deleted_at": null, "server_seq": 50, "user_id": "u", "tier": "premium"
                  }},
                  {"table": "lists", "row": {
                    "id": "l1", "created_at": "2026-09-19T21:30:00Z", "updated_at": "2026-09-19T21:30:00Z",
                    "deleted_at": null, "server_seq": 51, "user_id": "u", "name": "Thursday jam", "position": 0
                  }},
                  {"table": "tempo_marks", "row": {"id": "x1", "server_seq": 52}}
                ], "next_since": 52, "has_more": false}
                """)

        let page = try await liveSyncAPI(transport).pull(since: 49)

        #expect(page.rows.map(\.table) == [.entitlements, .lists])
        #expect(page.nextSince == 52)
        #expect(page.hasMore == false)
    }

    @Test func readsAnEventsPageAndKeepsATableThisBuildDoesNotKnow() async throws {
        let transport = RecordingTransport(
            body: """
                {"rows": [
                  {"table": "play_events", "row": {
                    "id": "p1", "server_seq": 8, "created_at": "2026-09-19T21:30:00.123456Z",
                    "context": "dock", "started_at": "2026-09-19T21:29:00Z", "listened_ms": 15000,
                    "recording_id": null, "link_id": "l1", "list_id": null, "tune_id": "t1"
                  }},
                  {"table": "tempo_marks", "row": {"id": "x1", "server_seq": 9}}
                ], "next_since": 9, "has_more": false}
                """)

        let page = try await liveSyncAPI(transport).events(since: 3)

        #expect(transport.requests.first?.request.path == "/v1/sync/events?since=3")
        #expect(page.nextSince == 9)
        #expect(page.hasMore == false)
        #expect(page.rows.map(\.table) == ["play_events", "tempo_marks"])
        let play = try PlayEvent(wire: try #require(page.rows.first?.row))
        #expect(play.context == "dock")
        #expect(play.createdAt == Timestamp(iso: "2026-09-19T21:30:00.123Z"))
        #expect(play.linkID == "l1")
    }

    @Test func givesUpOnAStalledEventsRequest() async throws {
        var api = liveSyncAPI(RecordingTransport(stall: true))
        api.eventsTimeout = .milliseconds(50)

        await #expect(throws: URLError(.timedOut)) {
            try await api.events(since: 0)
        }
    }

    @Test func readsAPushedPlaysResult() async throws {
        let transport = RecordingTransport(
            body: """
                {"results": [
                  {"table": "play_events", "id": "p1", "status": "applied", "reason": null, "row": {
                    "id": "p1", "server_seq": 4, "created_at": "2026-09-19T21:30:00Z", "context": "row",
                    "started_at": "2026-09-19T21:29:00Z", "listened_ms": 15000, "recording_id": "r1",
                    "link_id": null, "list_id": null, "tune_id": null
                  }}
                ]}
                """)

        let results = try await liveSyncAPI(transport).push([
            Change(table: .playEvents, op: .upsert, id: "p1", updatedAt: noon, data: ["context": .string("row")])
        ])

        #expect(results.map(\.table) == [.playEvents])
        #expect(try PlayEvent(wire: try #require(results.first?.row)).serverSeq == 4)
    }

    @Test func readsTheStorageUsageAndTheCountryCenter() async throws {
        let transport = RecordingTransport(
            body: """
                {"id": "u", "clerk_user_id": "user_1", "email": null, "created_at": "2026-09-11T00:00:00Z",
                 "storage": {"used_bytes": 5, "quota_bytes": 100, "max_file_bytes": 50,
                             "split_parent_max_file_bytes": 500},
                 "country_center": {"lat": 51.2, "lon": 10.4}}
                """)

        let account = try await liveSyncAPI(transport).account()

        #expect(
            account.storage
                == StorageUsage(usedBytes: 5, quotaBytes: 100, maxFileBytes: 50, splitParentMaxFileBytes: 500))
        #expect(account.countryCenter == Coordinate(lat: 51.2, lon: 10.4))
    }

    @Test func readsNoCountryCenterWhileTheCountryIsUnknown() async throws {
        let transport = RecordingTransport(
            body: """
                {"id": "u", "clerk_user_id": "user_1", "email": null, "created_at": "2026-09-11T00:00:00Z",
                 "storage": {"used_bytes": 5, "quota_bytes": 100, "max_file_bytes": 50,
                             "split_parent_max_file_bytes": 500},
                 "country_center": null}
                """)

        #expect(try await liveSyncAPI(transport).account().countryCenter == nil)
    }

    @Test func resolvesALink() async throws {
        let transport = RecordingTransport(
            body: """
                {"provider": "youtube", "url": "https://youtu.be/x", "provider_ref": "x", "title": "Tune",
                 "artwork_url": null}
                """)

        let link = try await liveSyncAPI(transport).resolveLink(url: "https://youtu.be/x")

        #expect(link == ResolvedLink(provider: "youtube", url: "https://youtu.be/x", providerRef: "x", title: "Tune"))
        #expect(try json(transport.requests.first?.body) == ["url": .string("https://youtu.be/x")])
    }

    @Test func namesAPoint() async throws {
        let transport = RecordingTransport(
            body: """
                {"name": "113 E Grayson St, Galax", "address": "113 E Grayson St, Galax, VA 24333",
                 "lat": 36.66, "lon": -80.92}
                """)

        let place = try await liveSyncAPI(transport).reversePlace(lat: 36.66, lon: -80.92)

        #expect(place == ReversedPlace(name: "113 E Grayson St, Galax", address: "113 E Grayson St, Galax, VA 24333"))
        let sent = try #require(transport.requests.first)
        #expect(sent.request.method == .get)
        #expect(sent.request.path?.hasPrefix("/v1/places/reverse?") == true)
        #expect(sent.request.path?.contains("lat=36.66") == true)
        #expect(sent.request.path?.contains("lon=-80.92") == true)
    }

    @Test func aPointWithNoPlaceIsNil() async throws {
        let transport = RecordingTransport(
            status: .notFound, body: #"{"type": "about:blank", "title": "x", "status": 404, "detail": "No place"}"#)

        #expect(try await liveSyncAPI(transport).reversePlace(lat: 0, lon: 0) == nil)
    }

    @Test func searchesEachServiceAndMapsTheGroups() async throws {
        let transport = RecordingTransport(
            body: """
                {"groups": [
                  {"provider": "apple_music", "status": "results", "search_url": "https://music.apple.com/us/search?term=x",
                   "results": [{"url": "https://music.apple.com/us/album/a?i=1", "provider": "apple_music",
                                "provider_ref": "1", "title": "Tune", "subtitle": "Player · Album",
                                "artwork_url": "https://art.test/a.jpg"}]},
                  {"provider": "tidal", "status": "unavailable", "results": [], "search_url": "https://tidal.com/search?q=x"},
                  {"provider": "spotify", "status": "search_only", "results": [], "search_url": "https://open.spotify.com/search/x"}
                ]}
                """)

        let response = try await liveSyncAPI(transport).searchRecordings(
            q: "Soldier's Joy Reel", providers: ["apple_music", "tidal", "spotify"], country: "IE")

        let sent = try #require(transport.requests.first)
        #expect(sent.request.method == .post)
        #expect(sent.request.path == "/v1/links/search")
        #expect(
            try json(sent.body) == [
                "q": .string("Soldier's Joy Reel"),
                "providers": .array([.string("apple_music"), .string("tidal"), .string("spotify")]),
                "country": .string("IE"),
            ])
        #expect(
            response.groups == [
                SearchGroup(
                    provider: "apple_music", status: .results,
                    results: [
                        SearchResult(
                            url: "https://music.apple.com/us/album/a?i=1", provider: "apple_music", providerRef: "1",
                            title: "Tune", subtitle: "Player · Album", artworkURL: "https://art.test/a.jpg")
                    ], searchURL: "https://music.apple.com/us/search?term=x"),
                SearchGroup(
                    provider: "tidal", status: .unavailable, results: [], searchURL: "https://tidal.com/search?q=x"),
                SearchGroup(
                    provider: "spotify", status: .searchOnly, results: [],
                    searchURL: "https://open.spotify.com/search/x"),
            ])
    }

    @Test(arguments: [("7", 7), (" 12 ", 12), (nil, nil), ("Wed, 21 Oct 2026 07:28:00 GMT", nil), ("-3", nil)])
    func throwsARateLimitedSearchWithTheWaitItNames(header: String?, seconds: Int?) async throws {
        var headers = HTTPFields()
        if let header { headers[.retryAfter] = header }
        let transport = RecordingTransport(
            status: .tooManyRequests, body: #"{"type": "about:blank", "title": "x", "status": 429, "detail": "x"}"#,
            headers: headers)

        await #expect(throws: APIStatusError(status: 429, retryAfterSeconds: seconds)) {
            try await liveSyncAPI(transport).searchRecordings(q: "x", providers: ["tidal"], country: "US")
        }
    }

    @Test(arguments: [(HTTPResponse.Status.internalServerError, 500), (.unprocessableContent, 422)])
    func throwsTheStatusOfAFailedRequest(status: HTTPResponse.Status, code: Int) async throws {
        let transport = RecordingTransport(
            status: status, body: #"{"type": "about:blank", "title": "x", "status": 422, "detail": "x"}"#)

        await #expect(throws: APIStatusError(status: code)) {
            try await liveSyncAPI(transport).pull(since: 0)
        }
    }

    @Test func classifiesAnUnreachableServerAsOffline() async throws {
        let transport = RecordingTransport(failure: URLError(.notConnectedToInternet))

        let error = await #expect(throws: (any Error).self) { try await liveSyncAPI(transport).pull(since: 0) }

        #expect(classifyFailure(try #require(error), isOffline: false) == .offline)
    }

    @Test func classifiesAMissingSessionTokenAsOffline() async throws {
        let transport = RecordingTransport()

        let error = await #expect(throws: (any Error).self) {
            try await liveSyncAPI(transport, token: nil).pull(since: 0)
        }

        #expect(transport.requests.isEmpty)
        #expect(classifyFailure(try #require(error), isOffline: false) == .offline)
        #expect(isAuthFailure(try #require(error)))
    }

    @Test func classifiesARefusedSessionAsUnauthorized() async throws {
        let transport = RecordingTransport(
            status: .unauthorized, body: #"{"type": "about:blank", "title": "x", "status": 422, "detail": "x"}"#)

        let error = await #expect(throws: (any Error).self) { try await liveSyncAPI(transport).pull(since: 0) }

        #expect(transport.requests.count == 2)
        #expect(classifyFailure(try #require(error), isOffline: false) == .unauthorized)
    }

    @Test func requestsAnUploadSlot() async throws {
        let transport = RecordingTransport(
            body: #"""
                {"url": "https://bucket.test/put/r1?sig=x", "expires_at": "2026-09-25T13:00:00Z",
                 "confirm_token": "t"}
                """#)

        let slot = try await liveSyncAPI(transport).requestUploadSlot(
            recordingID: "r1", bytes: 42, contentType: "audio/mp4")

        #expect(slot.url.absoluteString == "https://bucket.test/put/r1?sig=x")
        #expect(transport.requests.first?.request.path == "/v1/recordings/r1/upload-slot")
        #expect(
            try json(transport.requests.first?.body) == ["bytes": .integer(42), "content_type": .string("audio/mp4")])
    }

    @Test func theSlotGrantCarriesTheConfirmToken() async throws {
        let transport = RecordingTransport(
            body: #"""
                {"url": "https://bucket.test/put/r1?sig=x", "expires_at": "2026-09-25T13:00:00.250Z",
                 "confirm_token": "tok"}
                """#)

        let slot = try await liveSyncAPI(transport).requestUploadSlot(
            recordingID: "r1", bytes: 42, contentType: "audio/mp4")

        #expect(slot.confirmToken == "tok")
        #expect(slot.expiresAt == Timestamp(iso: "2026-09-25T13:00:00.250Z"))
    }

    @Test func theTokenConfirmSendsTheTokenAndNoSessionToken() async throws {
        let sessionTransport = RecordingTransport()
        let tokenTransport = RecordingTransport(status: .noContent, body: "")

        try await liveSyncAPI(sessionTransport, tokenTransport: tokenTransport)
            .confirmUpload(recordingID: "rec-1", token: "tok")

        let request = try #require(tokenTransport.requests.first?.request)
        #expect(request.path == "/v1/recordings/rec-1/uploaded-with-token")
        #expect(request.method == .post)
        #expect(request.headerFields[HTTPField.Name("X-Upload-Token")!] == "tok")
        #expect(request.headerFields[.authorization] == nil)
        #expect(sessionTransport.requests.isEmpty)
    }

    @Test func readsTheProblemOfARefusedSlot() async throws {
        let transport = RecordingTransport(
            status: .contentTooLarge,
            body: """
                {"type": "urn:crosstune:quota-exceeded", "title": "Quota exceeded", "status": 413,
                 "detail": "This recording would pass your storage quota."}
                """)

        await #expect(
            throws: APIStatusError(
                status: 413, problemType: quotaProblem, detail: "This recording would pass your storage quota.")
        ) {
            try await liveSyncAPI(transport).requestUploadSlot(recordingID: "r1", bytes: 42, contentType: "audio/mp4")
        }
    }

    @Test func retriesATranscode() async throws {
        let transport = RecordingTransport(status: .noContent, body: "")

        try await liveSyncAPI(transport).retryRecording(recordingID: "r1")

        #expect(transport.requests.map(\.request.path) == ["/v1/recordings/r1/retry"])
        #expect(transport.requests.map(\.request.method) == [.post])
    }

    @Test func refreshesBilling() async throws {
        let transport = RecordingTransport(status: .noContent, body: "")

        try await liveSyncAPI(transport).refreshBilling()

        #expect(transport.requests.map(\.request.path) == ["/v1/me/billing/refresh"])
        #expect(transport.requests.map(\.request.method) == [.post])
    }

    @Test(arguments: [
        (HTTPResponse.Status.unauthorized, 401), (.unprocessableContent, 422), (.badGateway, 502),
        (.serviceUnavailable, 503),
    ])
    func readsTheProblemOfARefusedBillingRefresh(status: HTTPResponse.Status, code: Int) async throws {
        let transport = RecordingTransport(
            status: status,
            body: """
                {"type": "urn:crosstune:billing-\(code)", "title": "x", "status": \(code),
                 "detail": "Refused with \(code)."}
                """)

        await #expect(
            throws: APIStatusError(
                status: code, problemType: "urn:crosstune:billing-\(code)", detail: "Refused with \(code).")
        ) {
            try await liveSyncAPI(transport).refreshBilling()
        }
    }

    @Test func readsTheWaitOfARateLimitedBillingRefresh() async throws {
        var headers = HTTPFields()
        headers[.retryAfter] = "7"
        let transport = RecordingTransport(
            status: .tooManyRequests,
            body: #"{"type": "about:blank", "title": "x", "status": 429, "detail": "x"}"#, headers: headers)

        await #expect(throws: APIStatusError(status: 429, retryAfterSeconds: 7)) {
            try await liveSyncAPI(transport).refreshBilling()
        }
    }

    /// Each call the API can refuse because the account is busy or past a limit.
    enum RefusableCall: CaseIterable, Sendable {
        case push, pull, events, notice, recordingSlot, recordingConfirmed, retry, scanSlot, scanUploaded

        func send(_ api: LiveSyncAPI) async throws {
            switch self {
            case .push: _ = try await api.push([])
            case .pull: _ = try await api.pull(since: 0)
            case .events: _ = try await api.events(since: 0)
            case .notice: try await api.recordNotice(.firstRecording)
            case .recordingSlot:
                _ = try await api.requestUploadSlot(recordingID: "r1", bytes: 42, contentType: "audio/mp4")
            case .recordingConfirmed: try await api.confirmUpload(recordingID: "r1", token: "token-r1")
            case .retry: try await api.retryRecording(recordingID: "r1")
            case .scanSlot: _ = try await api.scanUploadSlot(scanID: "s1", bytes: 42)
            case .scanUploaded: try await api.scanUploaded(scanID: "s1")
            }
        }
    }

    @Test(arguments: RefusableCall.allCases)
    func readsTheWaitOfARefusedCall(call: RefusableCall) async throws {
        var headers = HTTPFields()
        headers[.retryAfter] = "7"
        let transport = RecordingTransport(
            status: .tooManyRequests,
            body: #"{"type": "about:blank", "title": "x", "status": 429, "detail": "x"}"#, headers: headers)

        await #expect(throws: APIStatusError(status: 429, retryAfterSeconds: 7)) {
            try await call.send(liveSyncAPI(transport))
        }
    }

    @Test func readsTheProblemOfARetryRefusedForQuota() async throws {
        let transport = RecordingTransport(
            status: .contentTooLarge,
            body: """
                {"type": "urn:crosstune:quota-exceeded", "title": "Content Too Large", "status": 413,
                 "detail": "Storage quota exceeded"}
                """)

        await #expect(
            throws: APIStatusError(status: 413, problemType: quotaProblem, detail: "Storage quota exceeded")
        ) {
            try await liveSyncAPI(transport).retryRecording(recordingID: "r1")
        }
    }

    @Test func throwsTheStatusOfAnUndocumentedBillingRefreshFailure() async throws {
        let transport = RecordingTransport(
            status: .internalServerError, body: #"{"type": "about:blank", "title": "x", "status": 500, "detail": "x"}"#)

        await #expect(throws: APIStatusError(status: 500)) { try await liveSyncAPI(transport).refreshBilling() }
    }

    @Test func resolvesARelativeSignedURLAgainstTheStorageOrigin() async throws {
        let transport = RecordingTransport(
            body: #"""
                {"url": "/storage/crosstune-local/r1?sig=z", "expires_at": "2026-09-25T13:00:00Z",
                 "confirm_token": "t", "playback_rev": "abc12345", "playback_start_ms": 0}
                """#)
        let origin = URL(string: "http://localhost:5173")!

        let put = try await liveSyncAPI(transport, storageOrigin: origin)
            .requestUploadSlot(recordingID: "r1", bytes: 42, contentType: "audio/mp4")
        let get = try await liveSyncAPI(transport, storageOrigin: origin).downloadURL(recordingID: "r1")

        #expect(put.url.absoluteString == "http://localhost:5173/storage/crosstune-local/r1?sig=z")
        #expect(get.url.absoluteString == "http://localhost:5173/storage/crosstune-local/r1?sig=z")
    }

    @Test func refusesARelativeSignedURLWithNoStorageOrigin() async throws {
        let transport = RecordingTransport(
            body: #"""
                {"url": "/storage/crosstune-local/r1?sig=z", "expires_at": "2026-09-25T13:00:00Z",
                 "playback_rev": "abc12345", "playback_start_ms": 0}
                """#)

        await #expect(throws: LiveSyncAPI.InvalidSignedURL.self) {
            try await liveSyncAPI(transport).downloadURL(recordingID: "r1")
        }
    }

    @Test func readsADownloadURL() async throws {
        let transport = RecordingTransport(
            body: #"""
                {"url": "https://bucket.test/get/r1?sig=y", "expires_at": "2026-09-25T13:00:00Z",
                 "playback_rev": "abc12345", "playback_start_ms": 250}
                """#)

        let signed = try await liveSyncAPI(transport).downloadURL(recordingID: "r1")

        #expect(signed.url.absoluteString == "https://bucket.test/get/r1?sig=y")
        #expect(signed.playbackRev == "abc12345")
        #expect(signed.playbackStartMs == 250)
        #expect(transport.requests.first?.request.path == "/v1/recordings/r1/download")
    }

    @Test func readsAPeaksURL() async throws {
        let transport = RecordingTransport(
            body: #"""
                {"url": "https://bucket.test/peaks/r1?sig=y", "expires_at": "2026-09-25T13:00:00Z",
                 "peaks_rev": "abc12345"}
                """#)

        let signed = try await liveSyncAPI(transport).peaksURL(recordingID: "r1")

        #expect(signed.url.absoluteString == "https://bucket.test/peaks/r1?sig=y")
        #expect(signed.peaksRev == "abc12345")
        #expect(transport.requests.first?.request.path == "/v1/recordings/r1/peaks")
    }
}

/// Answers every request a `URLSession` configured with it sends, recording each one. One
/// stub serves one test at a time, keyed by the host its URLs use.
final class StubObjectStore: URLProtocol {
    struct Sent: Sendable {
        var method: String?
        var headers: [String: String]
        var body: Data?
    }

    private static let state = Mutex<(sent: [String: [Sent]], answers: [String: (Int, Data)])>(([:], [:]))

    /// A session whose requests to `host` get `status` and `body`.
    static func session(host: String, status: Int = 200, body: Data = Data()) -> URLSession {
        state.withLock { $0.answers[host] = (status, body) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubObjectStore.self]
        return URLSession(configuration: configuration)
    }

    static func sent(to host: String) -> [Sent] {
        state.withLock { $0.sent[host] ?? [] }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host() ?? ""
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read)
        let answer = Self.state.withLock { state in
            state.sent[host, default: []].append(
                Sent(method: request.httpMethod, headers: request.allHTTPHeaderFields ?? [:], body: body))
            return state.answers[host] ?? (200, Data())
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.1)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

struct ObjectTransferTests {
    let root = TemporaryRoot()
    var folder: URL { root.url }

    init() throws {
        try FileManager.default.createDirectory(at: root.url, withIntermediateDirectories: true)
    }

    @Test func putsAFileWithItsTypeAndNoSessionToken() async throws {
        let host = "put-\(UUID().uuidString.lowercased()).test"
        let file = folder.appending(path: "r1.m4a")
        try Data("audio bytes".utf8).write(to: file)
        let transport = RecordingTransport()

        try await liveSyncAPI(transport, session: StubObjectStore.session(host: host)).putObject(
            URL(string: "https://\(host)/put/r1?sig=x")!, file: file, contentType: "audio/mp4")

        let sent = try #require(StubObjectStore.sent(to: host).first)
        #expect(sent.method == "PUT")
        #expect(sent.headers["Content-Type"] == "audio/mp4")
        #expect(sent.body == Data("audio bytes".utf8))
        #expect(sent.headers["Content-Length"] == "11")
        #expect(sent.headers["Authorization"] == nil)
        #expect(transport.requests.isEmpty)
    }

    @Test func throwsTheStatusOfARefusedPut() async throws {
        let host = "refused-\(UUID().uuidString.lowercased()).test"
        let file = folder.appending(path: "r1.m4a")
        try Data("audio bytes".utf8).write(to: file)

        await #expect(throws: TransferError(status: 403)) {
            try await liveSyncAPI(RecordingTransport(), session: StubObjectStore.session(host: host, status: 403))
                .putObject(
                    URL(string: "https://\(host)/put/r1")!, file: file, contentType: "audio/mp4")
        }
    }

    @Test func getsAnObjectIntoItsDestination() async throws {
        let host = "get-\(UUID().uuidString.lowercased()).test"
        let destination = folder.appending(path: "d1.m4a")
        try Data("stale".utf8).write(to: destination)
        let session = StubObjectStore.session(host: host, body: Data("playback audio".utf8))

        try await liveSyncAPI(RecordingTransport(), session: session).getObject(
            URL(string: "https://\(host)/get/d1")!, to: destination)

        #expect(try Data(contentsOf: destination) == Data("playback audio".utf8))
    }

    @Test func throwsTheStatusOfARefusedGetAndWritesNothing() async throws {
        let host = "missing-\(UUID().uuidString.lowercased()).test"
        let destination = folder.appending(path: "d1.m4a")

        await #expect(throws: TransferError(status: 404)) {
            try await liveSyncAPI(RecordingTransport(), session: StubObjectStore.session(host: host, status: 404))
                .getObject(
                    URL(string: "https://\(host)/get/d1")!, to: destination)
        }
        #expect(FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) == false)
    }
}
