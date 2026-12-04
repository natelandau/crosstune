import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

/// Reads fixtures/file-limits, which the API test checks against the server's settings.
struct BuiltInLimitsTests {
    private struct Limits: Decodable {
        let recordingMaxFileBytes: Int64
        let scanMaxFileBytes: Int64

        enum CodingKeys: String, CodingKey {
            case recordingMaxFileBytes = "recording_max_file_bytes"
            case scanMaxFileBytes = "scan_max_file_bytes"
        }
    }

    @Test func builtInLimitsMatchTheServer() throws {
        let url = SharedCases.root.appending(path: "file-limits/limits.json")
        let limits = try JSONDecoder().decode(Limits.self, from: Data(contentsOf: url))

        #expect(BuiltInLimits.recordingFileBytes == limits.recordingMaxFileBytes)
        #expect(BuiltInLimits.scanFileBytes == limits.scanMaxFileBytes)
    }

    @Test func serverLimitsWinWhenPresent() {
        let storage = StorageUsage(usedBytes: 0, quotaBytes: 0, maxFileBytes: 500, splitParentMaxFileBytes: 2000)
        #expect(effectiveUploadLimits(storage) == UploadLimits(maxFileBytes: 500, splitParentMaxFileBytes: 2000))
        #expect(
            effectiveUploadLimits(nil)
                == UploadLimits(maxFileBytes: Int(BuiltInLimits.recordingFileBytes), splitParentMaxFileBytes: nil))
    }
}
