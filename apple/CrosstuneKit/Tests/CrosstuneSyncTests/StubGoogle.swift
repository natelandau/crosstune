import Foundation
import Synchronization

/// Answers every request of a `URLSession` in place of Google, so no test ever reaches it. Each stub
/// has a session of its own, so tests running at once never share an answer.
final class StubGoogle: URLProtocol {
    enum Answer: Sendable {
        case json(String, status: Int = 200)
        case bytes(Int)
        case redirect(to: String)
        case failure(URLError.Code)
        /// Sends this many bytes, and never ends the answer.
        case endless(Int)
        /// Never answers.
        case stall
    }

    struct Sent: Sendable {
        let url: URL
        let method: String?
        let headers: [String: String]
        let body: String
    }

    typealias Reply = @Sendable (URL) -> Answer

    private struct State {
        var replies: [String: Reply] = [:]
        var sent: [String: [Sent]] = [:]
        var stopped: [String: [URL]] = [:]
    }

    private static let state = Mutex(State())
    private static let idHeader = "X-Stub"

    static func session(id: String, reply: @escaping Reply) -> URLSession {
        state.withLock { $0.replies[id] = reply }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubGoogle.self]
        configuration.httpAdditionalHeaders = [idHeader: id]
        return URLSession(configuration: configuration)
    }

    static func sent(id: String) -> [Sent] { state.withLock { $0.sent[id] ?? [] } }

    /// The requests whose answer has ended, or that were cancelled.
    static func stopped(id: String) -> [URL] { state.withLock { $0.stopped[id] ?? [] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let id = request.value(forHTTPHeaderField: Self.idHeader) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data()
        let sent = Sent(
            url: url, method: request.httpMethod, headers: request.allHTTPHeaderFields ?? [:],
            body: String(decoding: body, as: UTF8.self))
        let reply = Self.state.withLock { state in
            state.sent[id, default: []].append(sent)
            return state.replies[id]
        }
        switch reply?(url) ?? .failure(.badURL) {
        case .json(let text, let status): answer(url, status: status, body: Data(text.utf8))
        case .bytes(let count): answer(url, status: 200, body: Data(repeating: UInt8(ascii: " "), count: count))
        case .redirect(let address):
            guard let target = URL(string: address),
                let response = HTTPURLResponse(
                    url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": address])
            else { return }
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            // What the session gets when it does not follow.
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let code): client?.urlProtocol(self, didFailWithError: URLError(code))
        case .endless(let count):
            answer(url, status: 200, body: Data(repeating: UInt8(ascii: " "), count: count), ends: false)
        case .stall: break
        }
    }

    override func stopLoading() {
        guard let url = request.url, let id = request.value(forHTTPHeaderField: Self.idHeader) else { return }
        Self.state.withLock { $0.stopped[id, default: []].append(url) }
    }

    private func answer(_ url: URL, status: Int, body: Data, ends: Bool = true) {
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        if ends { client?.urlProtocolDidFinishLoading(self) }
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return data }
            data.append(buffer, count: count)
        }
    }
}
