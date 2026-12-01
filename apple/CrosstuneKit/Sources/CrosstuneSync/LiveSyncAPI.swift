import CrosstuneAPI
import CrosstuneStore
import Foundation
import OpenAPIRuntime

/// ``SyncAPI`` over the generated API client, with recording files moved by `URLSession`.
public struct LiveSyncAPI: SyncAPI {
    let client: Client
    let tokenClient: Client
    let session: URLSession
    let storageOrigin: URL?
    /// How long one events page may take. A sync run waits behind an events pull, so a stalled
    /// request must not hold it for URLSession's full minute; this still outlasts the gateway
    /// retries while a sleeping API wakes.
    var eventsTimeout: Duration = .seconds(30)

    /// - Parameters:
    ///   - tokenClient: Sends the token confirm. It carries no session token, so a background
    ///     wake confirms an upload without reading the signed-in session.
    ///   - session: Moves recording files to and from their signed URLs.
    ///   - storageOrigin: Where a signed URL that names only a path resolves, as a browser
    ///     resolves it against the page. A local API signs storage URLs as `/storage/...` for
    ///     the web dev server's proxy; a hosted API signs absolute URLs and needs none.
    public init(client: Client, tokenClient: Client, session: URLSession = .crosstune, storageOrigin: URL? = nil) {
        self.client = client
        self.tokenClient = tokenClient
        self.session = session
        self.storageOrigin = storageOrigin
    }

    public func push(_ changes: [Change]) async throws -> [PushResult] {
        let request = Components.Schemas.PushRequest(changes: try changes.map(WireFormat.change))
        switch try await client.pushV1SyncPushPost(.init(body: .json(request))) {
        case .ok(let response): return try WireFormat.pushResults(response.body.json)
        case .unprocessableContent: throw APIStatusError(status: 422)
        case .tooManyRequests(let response):
            throw APIStatusError(status: 429, retryAfterSeconds: Self.seconds(response.headers.retryAfter))
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func pull(since: Int64) async throws -> PullPage {
        switch try await client.pullV1SyncPullGet(.init(query: .init(since: Int(since)))) {
        case .ok(let response): return try WireFormat.pullPage(response.body.json)
        case .unprocessableContent: throw APIStatusError(status: 422)
        case .tooManyRequests(let response):
            throw APIStatusError(status: 429, retryAfterSeconds: Self.seconds(response.headers.retryAfter))
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func events(since: Int64) async throws -> EventsPage {
        try await withThrowingTaskGroup(of: EventsPage.self) { [client, eventsTimeout] group in
            group.addTask {
                switch try await client.eventsV1SyncEventsGet(.init(query: .init(since: Int(since)))) {
                case .ok(let response): return try WireFormat.eventsPage(response.body.json)
                case .unprocessableContent: throw APIStatusError(status: 422)
                case .tooManyRequests(let response):
                    throw APIStatusError(status: 429, retryAfterSeconds: Self.seconds(response.headers.retryAfter))
                case .undocumented(let status, _): throw APIStatusError(status: status)
                }
            }
            group.addTask {
                try await Task.sleep(for: eventsTimeout)
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    public func account() async throws -> AccountSummary {
        switch try await client.meV1MeGet(.init()) {
        case .ok(let response):
            let me = try response.body.json
            let storage = me.storage
            return AccountSummary(
                storage: StorageUsage(
                    usedBytes: storage.usedBytes, quotaBytes: storage.quotaBytes, maxFileBytes: storage.maxFileBytes,
                    splitParentMaxFileBytes: storage.splitParentMaxFileBytes),
                countryCenter: me.countryCenter.map { Coordinate(lat: $0.lat, lon: $0.lon) })
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func recordNotice(_ notice: PlanNotice) async throws {
        switch try await client.recordNoticeV1MeNoticesPost(.init(body: .json(.init(notice: notice.rawValue)))) {
        case .noContent: return
        case .unprocessableContent: throw APIStatusError(status: 422)
        case .tooManyRequests(let response):
            throw APIStatusError(status: 429, retryAfterSeconds: Self.seconds(response.headers.retryAfter))
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func refreshBilling() async throws {
        switch try await client.refreshBillingV1MeBillingRefreshPost(.init()) {
        case .noContent: return
        case .unauthorized(let response): throw Self.refusal(401, try? response.body.applicationProblemJson)
        case .unprocessableContent(let response):
            throw Self.refusal(422, try? response.body.applicationProblemJson)
        case .tooManyRequests(let response):
            throw APIStatusError(status: 429, retryAfterSeconds: Self.seconds(response.headers.retryAfter))
        case .badGateway(let response): throw Self.refusal(502, try? response.body.applicationProblemJson)
        case .serviceUnavailable(let response):
            throw Self.refusal(503, try? response.body.applicationProblemJson)
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func resolveLink(url: String) async throws -> ResolvedLink {
        switch try await client.resolveV1LinksResolvePost(.init(body: .json(.init(url: url)))) {
        case .ok(let response):
            let link = try response.body.json
            return ResolvedLink(
                provider: link.provider, url: link.url, providerRef: link.providerRef, title: link.title,
                artworkURL: link.artworkUrl)
        case .unprocessableContent: throw APIStatusError(status: 422)
        case .tooManyRequests: throw APIStatusError(status: 429)
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func searchRecordings(q: String, providers: [String], country: String) async throws -> SearchResponse {
        let body = Components.Schemas.SearchRequest(country: country, providers: providers, q: q)
        switch try await client.searchV1LinksSearchPost(.init(body: .json(body))) {
        case .ok(let response):
            return SearchResponse(
                groups: try response.body.json.groups.map { group in
                    SearchGroup(
                        provider: group.provider, status: SearchGroup.Status(wire: group.status),
                        results: group.results.map { result in
                            SearchResult(
                                url: result.url, provider: result.provider, providerRef: result.providerRef,
                                title: result.title, subtitle: result.subtitle, artworkURL: result.artworkUrl)
                        }, searchURL: group.searchUrl)
                })
        case .unprocessableContent: throw APIStatusError(status: 422)
        case .tooManyRequests(let response):
            throw APIStatusError(status: 429, retryAfterSeconds: Self.seconds(response.headers.retryAfter))
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func reversePlace(lat: Double, lon: Double) async throws -> ReversedPlace? {
        switch try await client.reversePlaceV1PlacesReverseGet(.init(query: .init(lat: lat, lon: lon))) {
        case .ok(let response):
            let place = try response.body.json
            return ReversedPlace(name: place.name, address: place.address)
        case .notFound: return nil
        case .unprocessableContent: throw APIStatusError(status: 422)
        case .tooManyRequests(let response):
            throw APIStatusError(status: 429, retryAfterSeconds: Self.seconds(response.headers.retryAfter))
        case .serviceUnavailable: throw APIStatusError(status: 503)
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func requestUploadSlot(recordingID: String, bytes: Int64, contentType: String) async throws -> UploadSlot {
        let input = Operations.UploadSlotV1RecordingsRecordingIdUploadSlotPost.Input(
            path: .init(recordingId: recordingID),
            body: .json(.init(bytes: Int(bytes), contentType: contentType)))
        switch try await client.uploadSlotV1RecordingsRecordingIdUploadSlotPost(input) {
        case .ok(let response):
            let grant = try response.body.json
            return UploadSlot(
                url: try signedURL(grant.url), confirmToken: grant.confirmToken,
                expiresAt: Timestamp(grant.expiresAt))
        case .forbidden(let response): throw Self.refusal(403, try? response.body.applicationProblemJson)
        case .notFound(let response): throw Self.refusal(404, try? response.body.applicationProblemJson)
        case .conflict(let response): throw Self.refusal(409, try? response.body.applicationProblemJson)
        case .contentTooLarge(let response): throw Self.refusal(413, try? response.body.applicationProblemJson)
        case .unprocessableContent(let response):
            throw Self.refusal(422, try? response.body.applicationProblemJson)
        case .serviceUnavailable(let response):
            throw Self.refusal(503, try? response.body.applicationProblemJson)
        case .tooManyRequests(let response):
            throw APIStatusError(status: 429, retryAfterSeconds: Self.seconds(response.headers.retryAfter))
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func confirmUpload(recordingID: String, token: String) async throws {
        let input = Operations.UploadedWithTokenV1RecordingsRecordingIdUploadedWithTokenPost.Input(
            path: .init(recordingId: recordingID), headers: .init(xUploadToken: token))
        switch try await tokenClient.uploadedWithTokenV1RecordingsRecordingIdUploadedWithTokenPost(input) {
        case .noContent: return
        case .notFound(let response): throw Self.refusal(404, try? response.body.applicationProblemJson)
        case .conflict(let response): throw Self.refusal(409, try? response.body.applicationProblemJson)
        case .contentTooLarge(let response): throw Self.refusal(413, try? response.body.applicationProblemJson)
        case .unprocessableContent(let response):
            throw Self.refusal(422, try? response.body.applicationProblemJson)
        case .serviceUnavailable(let response):
            throw Self.refusal(503, try? response.body.applicationProblemJson)
        case .tooManyRequests(let response):
            throw APIStatusError(status: 429, retryAfterSeconds: Self.seconds(response.headers.retryAfter))
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func downloadURL(recordingID: String) async throws -> DownloadURL {
        let input = Operations.DownloadV1RecordingsRecordingIdDownloadGet.Input(path: .init(recordingId: recordingID))
        switch try await client.downloadV1RecordingsRecordingIdDownloadGet(input) {
        case .ok(let response):
            let signed = try response.body.json
            return DownloadURL(
                url: try signedURL(signed.url), playbackRev: signed.playbackRev,
                playbackStartMs: Int64(signed.playbackStartMs))
        case .notFound(let response): throw Self.refusal(404, try? response.body.applicationProblemJson)
        case .conflict(let response): throw Self.refusal(409, try? response.body.applicationProblemJson)
        case .unprocessableContent(let response):
            throw Self.refusal(422, try? response.body.applicationProblemJson)
        case .serviceUnavailable(let response):
            throw Self.refusal(503, try? response.body.applicationProblemJson)
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func peaksURL(recordingID: String) async throws -> PeaksURL {
        let input = Operations.PeaksV1RecordingsRecordingIdPeaksGet.Input(path: .init(recordingId: recordingID))
        switch try await client.peaksV1RecordingsRecordingIdPeaksGet(input) {
        case .ok(let response):
            let signed = try response.body.json
            return PeaksURL(url: try signedURL(signed.url), peaksRev: signed.peaksRev)
        case .notFound(let response): throw Self.refusal(404, try? response.body.applicationProblemJson)
        case .conflict(let response): throw Self.refusal(409, try? response.body.applicationProblemJson)
        case .unprocessableContent(let response):
            throw Self.refusal(422, try? response.body.applicationProblemJson)
        case .serviceUnavailable(let response):
            throw Self.refusal(503, try? response.body.applicationProblemJson)
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func scanUploadSlot(scanID: String, bytes: Int64) async throws -> SignedURL {
        let input = Operations.UploadSlotV1ScansScanIdUploadSlotPost.Input(
            path: .init(scanId: scanID), body: .json(.init(bytes: Int(bytes), contentType: .imageJpeg)))
        switch try await client.uploadSlotV1ScansScanIdUploadSlotPost(input) {
        case .ok(let response): return try signed(try response.body.json)
        case .forbidden(let response): throw Self.refusal(403, try? response.body.applicationProblemJson)
        case .notFound(let response): throw Self.refusal(404, try? response.body.applicationProblemJson)
        case .conflict(let response): throw Self.refusal(409, try? response.body.applicationProblemJson)
        case .contentTooLarge(let response): throw Self.refusal(413, try? response.body.applicationProblemJson)
        case .unprocessableContent(let response):
            throw Self.refusal(422, try? response.body.applicationProblemJson)
        case .serviceUnavailable(let response):
            throw Self.refusal(503, try? response.body.applicationProblemJson)
        case .tooManyRequests(let response):
            throw APIStatusError(status: 429, retryAfterSeconds: Self.seconds(response.headers.retryAfter))
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func scanUploaded(scanID: String) async throws {
        let input = Operations.UploadFinishedV1ScansScanIdUploadedPost.Input(path: .init(scanId: scanID))
        switch try await client.uploadFinishedV1ScansScanIdUploadedPost(input) {
        case .noContent: return
        case .notFound(let response): throw Self.refusal(404, try? response.body.applicationProblemJson)
        case .conflict(let response): throw Self.refusal(409, try? response.body.applicationProblemJson)
        case .contentTooLarge(let response): throw Self.refusal(413, try? response.body.applicationProblemJson)
        case .unprocessableContent(let response):
            throw Self.refusal(422, try? response.body.applicationProblemJson)
        case .serviceUnavailable(let response):
            throw Self.refusal(503, try? response.body.applicationProblemJson)
        case .tooManyRequests(let response):
            throw APIStatusError(status: 429, retryAfterSeconds: Self.seconds(response.headers.retryAfter))
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func scanDownload(scanID: String) async throws -> SignedURL {
        let input = Operations.DownloadV1ScansScanIdDownloadGet.Input(path: .init(scanId: scanID))
        switch try await client.downloadV1ScansScanIdDownloadGet(input) {
        case .ok(let response): return try signed(try response.body.json)
        case .notFound(let response): throw Self.refusal(404, try? response.body.applicationProblemJson)
        case .conflict(let response): throw Self.refusal(409, try? response.body.applicationProblemJson)
        case .unprocessableContent(let response):
            throw Self.refusal(422, try? response.body.applicationProblemJson)
        case .serviceUnavailable(let response):
            throw Self.refusal(503, try? response.body.applicationProblemJson)
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func retryRecording(recordingID: String) async throws {
        let input = Operations.RetryV1RecordingsRecordingIdRetryPost.Input(path: .init(recordingId: recordingID))
        switch try await client.retryV1RecordingsRecordingIdRetryPost(input) {
        case .noContent: return
        case .forbidden(let response): throw Self.refusal(403, try? response.body.applicationProblemJson)
        case .notFound(let response): throw Self.refusal(404, try? response.body.applicationProblemJson)
        case .conflict(let response): throw Self.refusal(409, try? response.body.applicationProblemJson)
        case .unprocessableContent(let response):
            throw Self.refusal(422, try? response.body.applicationProblemJson)
        case .serviceUnavailable(let response):
            throw Self.refusal(503, try? response.body.applicationProblemJson)
        case .contentTooLarge(let response): throw Self.refusal(413, try? response.body.applicationProblemJson)
        case .tooManyRequests(let response):
            throw APIStatusError(status: 429, retryAfterSeconds: Self.seconds(response.headers.retryAfter))
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }

    public func putObject(_ url: URL, file: URL, contentType: String) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        // The slot's signature covers the type, so the bucket refuses any other.
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        let (_, response) = try await session.upload(for: request, fromFile: file)
        try Self.checkTransfer(response)
    }

    public func getObject(_ url: URL, to destination: URL) async throws {
        let (downloaded, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: downloaded) }
        try Self.checkTransfer(response)
        if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: downloaded, to: destination)
    }

    /// A signed URL the server sent that does not parse.
    struct InvalidSignedURL: Error {
        // periphery:ignore - shown when the error is printed
        let value: String
    }

    private func signedURL(_ value: String) throws -> URL {
        guard let url = URL(string: value, relativeTo: storageOrigin)?.absoluteURL, url.host() != nil else {
            throw InvalidSignedURL(value: value)
        }
        return url
    }

    private func signed(_ value: Components.Schemas.SignedUrl) throws -> SignedURL {
        SignedURL(url: try signedURL(value.url))
    }

    /// A `Retry-After` given in whole seconds. The HTTP-date form, which this API never sends,
    /// reads as none.
    public static func seconds(_ retryAfter: String?) -> Int? {
        guard let value = retryAfter?.trimmingCharacters(in: .whitespaces), !value.isEmpty,
            value.allSatisfy(\.isASCII), value.allSatisfy(\.isNumber)
        else { return nil }
        return Int(value)
    }

    private static func refusal(_ status: Int, _ problem: Components.Schemas.Problem?) -> APIStatusError {
        APIStatusError(status: status, problemType: problem?._type, detail: problem?.detail)
    }

    private static func checkTransfer(_ response: URLResponse) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw TransferError(status: (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }
}

/// Moves values between the generated client's types and the store's JSON rows.
///
/// The store decodes a server row with `init(wire:)` from the JSON the API sent, so a generated
/// value goes back to JSON with the API client's own date format rather than being mapped
/// field by field.
enum WireFormat {
    private struct PushResponse: Decodable {
        var results: [Result]

        struct Result: Decodable {
            var table: SyncTable
            var id: String
            var status: String
            var reason: String?
            var row: JSONObject?
            var revived: Bool?
            var revivableTuneID: String?

            enum CodingKeys: String, CodingKey {
                case table, id, status, reason, row, revived
                case revivableTuneID = "revivable_tune_id"
            }
        }
    }

    private struct PullResponse: Decodable {
        var rows: [Row]
        var nextSince: Int64
        var hasMore: Bool

        struct Row: Decodable {
            var table: String
            var row: JSONObject
        }

        enum CodingKeys: String, CodingKey {
            case rows
            case nextSince = "next_since"
            case hasMore = "has_more"
        }
    }

    private struct EventsResponse: Decodable {
        var rows: [Row]
        var nextSince: Int64
        var hasMore: Bool

        struct Row: Decodable {
            var table: String
            var row: JSONObject
        }

        enum CodingKeys: String, CodingKey {
            case rows
            case nextSince = "next_since"
            case hasMore = "has_more"
        }
    }

    struct UnknownPushStatus: Error {
        // periphery:ignore - shown when the error is printed
        let status: String
    }

    static func change(_ change: Change) throws -> Components.Schemas.Change {
        Components.Schemas.Change(
            cascaded: change.cascaded?.map { Components.Schemas.RowRef(id: $0.id, table: $0.table.rawValue) },
            data: try change.data.map {
                try JSONDecoder().decode(Components.Schemas.Change.DataPayload.self, from: JSONEncoder().encode($0))
            },
            id: change.id,
            op: change.op.rawValue,
            resent: change.isRevivalResend ? true : nil,
            table: change.table.rawValue,
            updatedAt: change.updatedAt.date
        )
    }

    static func pushResults(_ response: Components.Schemas.PushResponse) throws -> [PushResult] {
        try reencode(response, as: PushResponse.self).results.map { result in
            guard let status = PushResult.Status(rawValue: result.status) else {
                throw UnknownPushStatus(status: result.status)
            }
            return PushResult(
                table: result.table, id: result.id, status: status, reason: result.reason, row: result.row,
                revived: result.revived ?? false, revivableTuneID: result.revivableTuneID)
        }
    }

    static func pullPage(_ response: Components.Schemas.PullResponse) throws -> PullPage {
        let page = try reencode(response, as: PullResponse.self)
        // A table this build does not store is skipped; the cursor still passes it.
        return PullPage(
            rows: page.rows.compactMap { row in
                SyncTable(rawValue: row.table).map { PulledRow(table: $0, row: row.row) }
            },
            nextSince: page.nextSince, hasMore: page.hasMore)
    }

    static func eventsPage(_ response: Components.Schemas.EventsResponse) throws -> EventsPage {
        let page = try reencode(response, as: EventsResponse.self)
        return EventsPage(
            rows: page.rows.map { PulledEvent(table: $0.table, row: $0.row) }, nextSince: page.nextSince,
            hasMore: page.hasMore)
    }

    private static func reencode<Value: Decodable>(_ value: some Encodable, as type: Value.Type) throws -> Value {
        let transcoder = APIDateTranscoder()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(transcoder.encode(date))
        }
        return try JSONDecoder().decode(type, from: encoder.encode(value))
    }
}
