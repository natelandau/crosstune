import Foundation
import OpenAPIURLSession

extension URLSession {
    /// The session for API requests and recording files. They carry a user's private data, so
    /// it has no URL cache and never writes a response to disk, where it would outlive sign-out.
    public static let crosstune = URLSession(configuration: .crosstune)

    /// As ``crosstune``, for an AI read. The API sends nothing until the read ends, which can be
    /// after its own limit of 120 seconds, and the usual timeout is 60.
    fileprivate static let crosstuneAIRead: URLSession = {
        let configuration = URLSessionConfiguration.crosstune
        configuration.timeoutIntervalForRequest = 130
        return URLSession(configuration: configuration)
    }()
}

extension URLSessionConfiguration {
    fileprivate static var crosstune: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return configuration
    }
}

extension URLSessionTransport {
    /// The API transport, over ``Foundation/URLSession/crosstune``.
    public static let crosstune = URLSessionTransport(configuration: .init(session: .crosstune))

    /// The transport for an AI read, which waits longer for its answer than ``crosstune`` does.
    public static let crosstuneAIRead = URLSessionTransport(configuration: .init(session: .crosstuneAIRead))
}
