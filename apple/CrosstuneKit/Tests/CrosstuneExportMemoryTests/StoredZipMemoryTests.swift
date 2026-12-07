import Foundation
import Testing

@testable import CrosstuneExport

// A test target of its own, so its process runs no other test: the footprint counts the whole
// process, and another test's memory, taken while the zip is written, would read as growth.

#if canImport(Darwin)
    /// The memory this process holds now, as the system counts it against an app's limit.
    private func footprint(sourceLocation: SourceLocation = #_sourceLocation) throws -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        try #require(result == KERN_SUCCESS, sourceLocation: sourceLocation)
        return info.phys_footprint
    }

    @Test func memoryStaysFlatWhileZippingALargeFile() async throws {
        let scratch = FileManager.default.temporaryDirectory
            .appending(path: "crosstune-zip-memory-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let size = 192 << 20
        let big = scratch.appending(path: "big.m4a")
        FileManager.default.createFile(atPath: big.path(percentEncoded: false), contents: nil)
        let handle = try FileHandle(forWritingTo: big)
        let chunk = Data(repeating: 7, count: 1 << 20)
        for _ in 0..<(size >> 20) { try handle.write(contentsOf: chunk) }
        try handle.close()

        // Detached, as the export runs, so no outer autorelease pool drains between chunks. The
        // samples follow each pass over the file, while anything it failed to free is still held.
        let growth = try await Task.detached {
            let baseline = try footprint()
            var highest = baseline
            try writeStoredZip(
                [ZipEntry(path: "big.m4a", source: .file(big))], to: scratch.appending(path: "out.zip"),
                modified: Date(timeIntervalSince1970: 1_790_000_000), timeZone: TimeZone(identifier: "UTC")!,
                onEntry: { _ in highest = max(highest, (try? footprint()) ?? 0) },
                betweenPasses: { _ in highest = max(highest, try footprint()) })
            return highest - baseline
        }.value

        #expect(growth < 64 << 20, "footprint grew by \(growth >> 20) MiB")
    }
#endif
