import Foundation
import os

/// The log of the import. An error goes in it only through ``failure(_:_:)``.
enum ImportLog {
    static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "import")

    /// Logs only the kind of the error, since its description can hold a file's name or what the person
    /// gave.
    static func failure(_ message: StaticString, _ error: any Error) {
        let kind = error as NSError
        logger.warning("\(message, privacy: .public): \(kind.domain, privacy: .public) \(kind.code)")
    }
}
