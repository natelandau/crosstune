import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneStore

/// The lists a screen shows before anything removes a user's recordings and scans.
@Suite(.timeLimit(.minutes(1))) struct LocalOnlyItemsTests {
    let root = TemporaryRoot()
    let store: CrosstuneStore

    init() throws {
        store = try root.open()
    }

    /// One recording or scan in each state the lists tell apart.
    func putEveryKind() async throws {
        for name in ["unsent.m4a", "downloaded.m4a"] {
            try Data("audio".utf8).write(to: store.audioFolder.appending(path: name))
        }
        try FileManager.default.createDirectory(at: store.scansFolder, withIntermediateDirectories: true)
        for name in ["capturedScan.jpg", "downloadedScan.jpg"] {
            try Data("scan".utf8).write(to: store.scansFolder.appending(path: name))
        }
        try await store.write { writer in
            try Tune(id: "t1", title: "Soldier's Joy").insert(writer.db)
            try Recording(
                id: "unsent", createdAt: noon, tuneID: "t1", source: "microphone", addedAt: noon, label: "Fast take"
            ).insert(writer.db)
            try RecordingFile(id: "unsent", localState: .captured, fileName: "unsent.m4a", localDurationMs: 4_000)
                .insert(writer.db)
            try writer.put(Recording(id: "held", createdAt: noon, tuneID: "t1", source: "link", state: "processing"))
            try writer.addLocalOnlyRows(["held"])
            try Recording(id: "downloaded", createdAt: noon, serverSeq: 3, tuneID: nil, source: "microphone")
                .insert(writer.db)
            try RecordingFile(id: "downloaded", localState: .downloaded, fileName: "downloaded.m4a")
                .insert(writer.db)
            try Recording(id: "notArrived", createdAt: noon, serverSeq: 4, tuneID: nil, source: "microphone")
                .insert(writer.db)
            try RecordingFile(id: "notArrived", localState: .uploaded).insert(writer.db)
            try ScanRecord(id: "capturedScan", createdAt: noon, tuneID: "t1", width: 600, height: 800)
                .insert(writer.db)
            try ScanFile(scanID: "capturedScan", fileName: "capturedScan.jpg", origin: .captured).insert(writer.db)
            try ScanRecord(
                id: "downloadedScan", createdAt: noon, serverSeq: 5, tuneID: "t1", width: 600, height: 800,
                state: "ready"
            ).insert(writer.db)
            try ScanFile(scanID: "downloadedScan", fileName: "downloadedScan.jpg", origin: .downloaded)
                .insert(writer.db)
            try ScanRecord(
                id: "scanNotArrived", createdAt: noon, serverSeq: 6, tuneID: "t1", width: 600, height: 800,
                state: "ready"
            ).insert(writer.db)
            try ScanFile(scanID: "scanNotArrived", fileName: "scanNotArrived.jpg", origin: .downloaded)
                .insert(writer.db)
        }
    }

    @Test func workTheServerLacksListsRecordingsAndScansNotOnTheServer() async throws {
        try await putEveryKind()

        let items = try await store.listWorkServerLacks()

        #expect(Set(items.map(\.id)) == ["unsent", "held", "capturedScan"])
        let unsent = try #require(items.first { $0.id == "unsent" })
        #expect(unsent.kind == .recording)
        #expect(unsent.title == "Fast take", "a recording's own name wins over its tune's")
        #expect(unsent.durationMs == 4_000)
        #expect(items.first { $0.id == "held" }?.title == "Soldier's Joy")
        #expect(items.first { $0.id == "capturedScan" }?.kind == .scan)
    }

    @Test func audioOnDeviceListsEveryRecordingAndScanWithItsFileHere() async throws {
        try await putEveryKind()

        let items = try await store.listAudioOnDevice()

        #expect(Set(items.map(\.id)) == ["unsent", "downloaded", "capturedScan", "downloadedScan"])
    }

    @Test func aDeletedRecordingIsNotListed() async throws {
        try await putEveryKind()
        try await store.write { writer in try writer.tombstone(Recording.self, id: "unsent") }

        #expect(try await store.listWorkServerLacks().map(\.id).contains("unsent") == false)
        #expect(try await store.listAudioOnDevice().map(\.id).contains("unsent") == false)
    }

    /// A capture a crash cut short has its file and file row before its recording row lands.
    @Test func aCaptureWithNoRecordingRowIsListedInBothLists() async throws {
        try Data("audio".utf8).write(to: store.audioFolder.appending(path: "cut.m4a"))
        try await store.write { writer in
            try RecordingFile(id: "cut", localState: .captured, fileName: "cut.m4a", localDurationMs: 2_000)
                .insert(writer.db)
        }

        for items in [try await store.listWorkServerLacks(), try await store.listAudioOnDevice()] {
            #expect(items.map(\.id) == ["cut"])
            #expect(items.first?.durationMs == 2_000)
        }
    }

    /// A capture whose first row never landed has only its file, which nothing else names. It is
    /// listed, and a clear no one confirmed keeps it.
    @Test func aCaptureWithNoRowsIsListedAndKept() async throws {
        let id = UUID().uuidString.lowercased()
        try Data("audio".utf8).write(to: store.audioFolder.appending(path: "\(id).\(CrosstuneStore.captureExtension)"))

        for items in [try await store.listWorkServerLacks(), try await store.listAudioOnDevice()] {
            #expect(items.map(\.id) == [id])
            #expect(items.map(\.kind) == [.recording])
        }
        #expect(store.isKeptByAClear)
    }

    /// An imported AAC file keeps the capture extension under a name its row holds, so it is that
    /// recording's audio, never a capture with no rows.
    @Test func anUploadedAACImportIsNotACaptureWithNoRows() async throws {
        let id = UUID().uuidString.lowercased()
        let fileName = "\(id)-import.\(CrosstuneStore.captureExtension)"
        try Data("audio".utf8).write(to: store.audioFolder.appending(path: fileName))
        try await store.write { writer in
            // Inserted, not put, so no edit waits to send and only the file decides.
            try Recording(id: id, createdAt: noon, tuneID: nil, source: "import", addedAt: noon).insert(writer.db)
            try RecordingFile(id: id, localState: .uploaded, fileName: fileName, bytes: 5).insert(writer.db)
        }

        #expect(try await store.listAudioOnDevice().map(\.id) == [id])
        #expect(try await store.listWorkServerLacks().isEmpty)
        #expect(!store.isKeptByAClear)
    }

    @Test func recoveredFilesAreListedByNameInBothLists() async throws {
        let recoveredScans = store.recoveredFolder.appending(path: "scans", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: recoveredScans, withIntermediateDirectories: true)
        try Data([1]).write(to: store.recoveredFolder.appending(path: "lost.m4a"))
        try Data([1]).write(to: recoveredScans.appending(path: "lost.jpg"))

        for items in [try await store.listWorkServerLacks(), try await store.listAudioOnDevice()] {
            #expect(items.allSatisfy { $0.kind == .recoveredFile })
            #expect(Set(items.map(\.title)) == ["lost.m4a", "lost.jpg"])
            #expect(items.allSatisfy { $0.durationMs == nil })
        }
    }
}
