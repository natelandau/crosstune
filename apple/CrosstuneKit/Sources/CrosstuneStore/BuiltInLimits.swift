import Foundation

/// The file caps and the free recording count the server enforces. A device with no account never
/// receives them, so the app holds them to refuse the same files the server would.
public enum BuiltInLimits {
    /// The largest recording file the server accepts, as `recording_max_file_bytes` in
    /// `api/src/crosstune/config.py`.
    public static let recordingFileBytes: Int64 = 50_000_000
    /// The largest scan image the server accepts, as `scan_max_file_bytes` in the same file.
    public static let scanFileBytes: Int64 = 5_242_880
    /// The recordings a free plan plays.
    public static let freeRecordings = Int(Entitlement.defaultFreeRecordingLimit)
}

/// The per-file upload caps in force.
public struct UploadLimits: Equatable, Sendable {
    public let maxFileBytes: Int
    /// The cap for a split parent's upload; nil when the server has not reported one.
    public let splitParentMaxFileBytes: Int?

    public init(maxFileBytes: Int, splitParentMaxFileBytes: Int?) {
        self.maxFileBytes = maxFileBytes
        self.splitParentMaxFileBytes = splitParentMaxFileBytes
    }
}

/// The caps to hold a file to: the server's when `storage` has them, the built-in ones otherwise.
/// Call it wherever a file is checked, so an account and a device with no account refuse the same files.
public func effectiveUploadLimits(_ storage: StorageUsage?) -> UploadLimits {
    UploadLimits(
        maxFileBytes: storage?.maxFileBytes ?? Int(BuiltInLimits.recordingFileBytes),
        splitParentMaxFileBytes: storage?.splitParentMaxFileBytes)
}
