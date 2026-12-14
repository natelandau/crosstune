import CoreGraphics
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import CrosstuneCommands
@testable import CrosstuneUI

private func makeTune(_ store: CrosstuneStore, _ title: String = "Soldier's Joy") async throws -> String {
    try await Commands(store: store).createTune(
        TuneInput(title: title), userTune: UserTuneInput(status: "known"), at: noon
    ).tuneID
}

/// A small scan, prepared once, so many can be written quickly.
private let preparedOnce = Result { try PreparedScan.make(from: jpeg(width: 17, height: 22)) }

private func preparedScan() throws -> PreparedScan {
    try preparedOnce.get()
}

private func record(state: String = "ready", width: Int = 1700, height: Int = 2200) -> ScanRecord {
    ScanRecord(
        id: UUID().uuidString, createdAt: noon, tuneID: "tune", position: 0, width: width, height: height
    )
    .with(state: state)
}

extension ScanRecord {
    fileprivate func with(state: String) -> ScanRecord {
        var copy = self
        copy.state = state
        return copy
    }
}

/// A real JPEG of the given size, for the thumbnail decoder.
private func jpeg(width: Int, height: Int) -> Data {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let output = NSMutableData()
    let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination))
    return output as Data
}

@MainActor
@Suite struct ScansUITests {
    // MARK: Section

    @Test func sectionShowsAddWithNoScans() {
        let layout = ScansSectionLayout(scanCount: 0)

        #expect(layout.canAdd)
        #expect(layout.limitNote == nil)
    }

    @Test func addDisabledAtTwentyScans() {
        let almost = ScansSectionLayout(scanCount: 19)
        #expect(almost.canAdd)
        #expect(almost.limitNote == nil)

        let full = ScansSectionLayout(scanCount: maxScansPerTune)
        #expect(full.canAdd == false)
        #expect(full.limitNote == ScanCopy.limitNote)
    }

    @Test func storageFullScanIsMarked() {
        let pending = record(state: ScanRecord.pendingUpload)
        let full = Scan(
            record: pending,
            file: ScanFile(
                scanID: pending.id, fileName: "a.jpg", origin: .captured, error: ScanFile.storageFullError))
        #expect(ScanCopy.status(for: full) == ScanCopy.storageFull)

        let refused = Scan(
            record: pending,
            file: ScanFile(
                scanID: pending.id, fileName: "a.jpg", origin: .captured, error: ScanFile.refusedError))
        #expect(ScanCopy.status(for: refused) == ScanCopy.refused)

        let tooLarge = Scan(
            record: pending,
            file: ScanFile(
                scanID: pending.id, fileName: "a.jpg", origin: .captured, error: "HTTP 413: File too large"))
        #expect(ScanCopy.status(for: tooLarge) == ScanCopy.notUploaded)

        let blank = Scan(
            record: pending,
            file: ScanFile(scanID: pending.id, fileName: "a.jpg", origin: .captured, error: ""))
        #expect(ScanCopy.status(for: blank) == nil)

        #expect(ScanCopy.status(for: Scan(record: pending, file: nil)) == ScanCopy.waiting)

        let ready = record()
        #expect(ScanCopy.status(for: Scan(record: ready, file: nil)) == nil)
        #expect(
            ScanCopy.status(
                for: Scan(
                    record: ready, file: ScanFile(scanID: ready.id, fileName: "b.jpg", origin: .downloaded)))
                == nil)
    }

    // Literal on purpose: these pin the words to web/src/features/scans/scanCopy.ts, which
    // the web's end-to-end specs query by name, so the two clients never drift apart.
    @Test func labelsMatchTheWebClient() throws {
        try expectMatchesWeb(
            "web/src/features/scans/scanCopy.ts",
            [
                ("SCANS", ScanCopy.scans), ("ADD_SCANS", ScanCopy.addScans),
                ("DELETE_SCAN_TITLE", ScanCopy.deleteTitle), ("SCAN_UNREADABLE", ScanCopy.unreadableScan),
                ("INVERT", ScanCopy.invert), ("SCAN_STORAGE_FULL", ScanCopy.storageFull),
                ("SCAN_REFUSED", ScanCopy.refused), ("SCAN_WAITING", ScanCopy.waiting),
                ("SCAN_NOT_UPLOADED", ScanCopy.notUploaded), ("MOVE_EARLIER", ScanViewerAction.moveEarlierTitle),
                ("MOVE_LATER", ScanViewerAction.moveLaterTitle),
            ])
    }

    @Test func numbersScansFromOne() {
        #expect(ScanCopy.scan(0) == "Scan 1")
        #expect(ScanCopy.deleteScan(0) == "Delete Scan 1")
    }

    @Test func numberedAndCountedCopy() {
        #expect(ScanCopy.scanCount(index: 1, total: 3) == "2 of 3")
        #expect(ScanCopy.openScan(0) == "Open scan 1")
        #expect(ScanCopy.deleteScan(2) == "Delete Scan 3")
        #expect(ScanCopy.scansNotAdded(1) == "1 scan was not added. \(ScanCopy.limitNote)")
        #expect(ScanCopy.scansNotAdded(3) == "3 scans were not added. \(ScanCopy.limitNote)")
        #expect(ScanCopy.unreadable(["a.heic"]) == "\"a.heic\" is not an image Crosstune can read.")
        #expect(
            ScanCopy.unreadable(["a.heic", "b.tiff", "c.pdf"])
                == "\"a.heic\", \"b.tiff\", and \"c.pdf\" are not images Crosstune can read.")
    }

    // MARK: Add menu

    @Test func scanHiddenWhenUnsupported() {
        #expect(ScanAddChoice.available(scanSupported: false, photoLibrary: true) == [.photo, .file])
        #expect(ScanAddChoice.available(scanSupported: true, photoLibrary: true) == [.scan, .photo, .file])
        // The Mac offers neither the camera nor the photo library.
        #expect(ScanAddChoice.available(scanSupported: false, photoLibrary: false) == [.file])
    }

    // MARK: Row action

    @Test func rowOffersScansOnlyWithScans() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let withScans = try await makeTune(store, "Soldier's Joy")
        let without = try await makeTune(store, "Cluck Old Hen")
        let emptied = try await makeTune(store, "Kitchen Girl")
        try await commands.addScans(tuneID: withScans, scans: [preparedScan()], at: noon)
        let gone = try await commands.addScans(tuneID: emptied, scans: [preparedScan()], at: noon)
        try await commands.deleteScan(gone[0], at: later(1))

        let tunes = try await store.read { db in try ScanTunes.fetch(db) }

        #expect(tunes == [withScans])
        #expect(
            TuneRowActions.scansAction(tuneID: withScans, tunesWithScans: tunes) { _ in }
                != nil)
        #expect(
            TuneRowActions.scansAction(tuneID: without, tunesWithScans: tunes) { _ in }
                == nil)
        #expect(
            TuneRowActions.scansAction(tuneID: emptied, tunesWithScans: tunes) { _ in }
                == nil)
    }

    // MARK: Viewer

    @Test func viewerOpensAtStartIndex() {
        let ids = ["a", "b", "c"]
        #expect(ScanPager.initialScan(ids: ids, startIndex: 0) == "a")
        #expect(ScanPager.initialScan(ids: ids, startIndex: 2) == "c")
        // A scan deleted between the tap and the open still lands on a scan.
        #expect(ScanPager.initialScan(ids: ids, startIndex: 7) == "c")
        #expect(ScanPager.initialScan(ids: [], startIndex: 0) == nil)
        #expect(ScanPager.indicator(shown: "b", ids: ids) == "2 of 3")
        // A scan that left the tune shows the nearest one's count rather than nothing.
        #expect(ScanPager.indicator(shown: "gone", ids: ids) == "1 of 3")
    }

    @Test(arguments: [
        (index: 0, count: 3, earlier: false, later: true),
        (index: 1, count: 3, earlier: true, later: true),
        (index: 2, count: 3, earlier: true, later: false),
        (index: 0, count: 1, earlier: false, later: false),
    ])
    func theViewerMovesAScanOnlyWhereThereIsAPlaceToGo(index: Int, count: Int, earlier: Bool, later: Bool) {
        #expect(ScanViewerAction.moveEarlier.isEnabled(index: index, count: count, hasFile: true) == earlier)
        #expect(ScanViewerAction.moveLater.isEnabled(index: index, count: count, hasFile: true) == later)
        #expect(ScanViewerAction.delete.isEnabled(index: index, count: count, hasFile: false))
    }

    @Test(arguments: [true, false])
    func theViewerSharesAScanOnlyOnceItsImageIsOnThisDevice(hasFile: Bool) {
        #expect(ScanViewerAction.share.isEnabled(index: 0, count: 2, hasFile: hasFile) == hasFile)
    }

    @Test func eachMoveTakesTheOpenScanOnePlaceAndTheViewerStaysOnIt() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let tuneID = try await makeTune(store)
        let ids = try await Commands(store: store).addScans(
            tuneID: tuneID, scans: [preparedScan(), preparedScan(), preparedScan()], at: noon)
        let viewer = ScanViewerModel(store: store, tuneID: tuneID)
        try await eventually { viewer.shownIDs == ids }

        viewer.move(ids[0], .moveLater)

        let later = [ids[1], ids[0], ids[2]]
        #expect(viewer.shownIDs == later)
        #expect(ScanPager.shownAfterChange(ids[0], from: ids, to: later) == ids[0])
        #expect(ScanPager.indicator(shown: ids[0], ids: later) == "2 of 3")
        try await eventually { try await store.read { db in try db.liveScanOrder(tuneID: tuneID) } == later }

        viewer.move(ids[0], .moveEarlier)

        #expect(viewer.shownIDs == ids)
        try await eventually { try await store.read { db in try db.liveScanOrder(tuneID: tuneID) } == ids }
    }

    /// The scan that took the deleted one's place, the one before it when the last went, or
    /// none, which closes the viewer.
    @Test(
        arguments: [
            (shown: "b", old: ["a", "b", "c"], new: ["a", "c"], next: "c"),
            (shown: "c", old: ["a", "b", "c"], new: ["a", "b"], next: "b"),
            (shown: "a", old: ["a"], new: [], next: nil),
        ] as [(shown: String, old: [String], new: [String], next: String?)])
    func afterADeleteTheViewerOpensTheNextScan(shown: String, old: [String], new: [String], next: String?) {
        #expect(ScanPager.shownAfterChange(shown, from: old, to: new) == next)
    }

    @Test func deletingTheLastScanClosesTheViewer() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let tuneID = try await makeTune(store)
        let ids = try await Commands(store: store).addScans(
            tuneID: tuneID, scans: [preparedScan(), preparedScan()], at: noon)
        let viewer = ScanViewerModel(store: store, tuneID: tuneID)
        try await eventually { viewer.shownIDs == ids }

        await viewer.delete(ids[0])
        try await eventually { viewer.shownIDs == [ids[1]] }
        await viewer.delete(ids[1])

        try await eventually { viewer.phase == .gone }
        #expect(viewer.failure == nil)
    }

    @Test func zoomTogglesBetweenFitAndTwice() {
        #expect(ScanZoom.toggled(1) == 2)
        #expect(ScanZoom.toggled(2) == 1)
        #expect(ScanZoom.toggled(3.4) == 1)
        #expect(ScanZoom.clamped(0.5) == 1)
        #expect(ScanZoom.clamped(9) == ScanZoom.maximum)
    }

    @Test func aPanStaysWithinTheZoomedScan() {
        // A portrait scan fitted to a 400 by 400 box is 300 wide, so at 2x it overflows by 100 on
        // each side across and by 200 up and down.
        let box = CGSize(width: 400, height: 400)
        let far = CGSize(width: 900, height: -900)
        #expect(
            ScanZoom.clampedOffset(far, container: box, aspectRatio: 0.75, scale: 2)
                == CGSize(width: 100, height: -200))
        #expect(
            ScanZoom.clampedOffset(CGSize(width: 40, height: 50), container: box, aspectRatio: 0.75, scale: 2)
                == CGSize(width: 40, height: 50))
        // At 1.2x the scan is still narrower than the box, so it cannot move sideways.
        #expect(
            ScanZoom.clampedOffset(far, container: box, aspectRatio: 0.75, scale: 1.2).width == 0)
        #expect(ScanZoom.clampedOffset(far, container: box, aspectRatio: 0.75, scale: 1) == .zero)
        #expect(ScanZoom.clampedOffset(far, container: .zero, aspectRatio: 0.75, scale: 2) == .zero)
    }

    @Test func aPanPastTheNewEdgeComesBackWhenTheContainerTurns() {
        // A portrait scan at 2x on a portrait phone overflows by 195 across and 98 up and down;
        // turned to landscape, the scan no longer overflows across at all.
        let portrait = CGSize(width: 390, height: 844)
        let landscape = CGSize(width: 844, height: 390)
        let panned = ScanZoom.clampedOffset(
            CGSize(width: 900, height: 900), container: portrait, aspectRatio: 0.75, scale: 2)
        #expect(panned == CGSize(width: 195, height: 98))
        #expect(
            ScanZoom.clampedOffset(panned, container: landscape, aspectRatio: 0.75, scale: 2)
                == CGSize(width: 0, height: 98))
    }

    // MARK: Thumbnails

    @Test func regularWidthScansGrow() {
        #if os(iOS)
            #expect(ScansSection.thumbnailHeight(regular: true) > ScansSection.thumbnailHeight(regular: false))
        #else
            #expect(ScansSection.thumbnailHeight(regular: true) == ScansSection.thumbnailHeight(regular: false))
        #endif
    }

    @Test func thumbnailsDecodeAtTheirPixelHeightAndNeverUpscale() throws {
        let root = TemporaryRoot()
        try FileManager.default.createDirectory(at: root.url, withIntermediateDirectories: true)
        let tall = root.url.appending(path: "tall.jpg")
        try jpeg(width: 600, height: 900).write(to: tall)
        // A 120 pt row and a 180 pt tile, on a 2x screen.
        #expect(ScanThumbnail.pixelHeight(height: 120, scale: 2) == 240)
        #expect(ScanThumbnail.pixelHeight(height: 180, scale: 2) == 360)
        let image = try #require(ScanThumbnail.decode(tall, height: 240))
        #expect(image.height == 240)
        #expect(image.width == 160)
        let large = try #require(ScanThumbnail.decode(tall, height: 360))
        #expect(large.height == 360)
        #expect(large.width == 240)

        let small = root.url.appending(path: "small.jpg")
        try jpeg(width: 100, height: 50).write(to: small)
        let kept = try #require(ScanThumbnail.decode(small, height: 240))
        #expect(kept.height == 50)
        #expect(kept.width == 100)

        let broken = root.url.appending(path: "broken.jpg")
        try Data([0x00, 0x01]).write(to: broken)
        #expect(ScanThumbnail.decode(broken, height: 240) == nil)
    }

    @MainActor
    @Test func aThumbnailStillShowsAfterTheCacheIsEmptied() async throws {
        let root = TemporaryRoot()
        let url = try writtenJPEG(in: root)
        let cache = ThumbnailCache(countLimit: 10)
        let image = try #require(await ScanThumbnail.load(key: "p/scan.jpg", url: url, pixelHeight: 240, cache: cache))

        cache.removeAll()

        let decoded: (key: String, image: CGImage?) = ("p/scan.jpg", image)
        #expect(ScanThumbnail.shown(key: "p/scan.jpg", decoded: decoded, cache: cache) === image)
        #expect(ScanThumbnail.shown(key: "other/scan.jpg", decoded: decoded, cache: cache) == nil)
    }

    /// The cache may drop an entry at any time, so the image goes in just before the load reads it.
    @MainActor
    @Test func aCachedThumbnailLoadsWithoutItsFile() async throws {
        let root = TemporaryRoot()
        let image = try #require(ScanThumbnail.decode(try writtenJPEG(in: root), height: 240))
        let cache = ThumbnailCache(countLimit: 10)
        cache.insert(image, for: "p/scan.jpg")

        let missing = root.url.appending(path: "gone.jpg")
        #expect(await ScanThumbnail.load(key: "p/scan.jpg", url: missing, pixelHeight: 240, cache: cache) === image)
    }

    private func writtenJPEG(in root: TemporaryRoot) throws -> URL {
        try FileManager.default.createDirectory(at: root.url, withIntermediateDirectories: true)
        let url = root.url.appending(path: "scan.jpg")
        try jpeg(width: 300, height: 400).write(to: url)
        return url
    }

    @Test func thumbnailKeyFollowsTheScanAndItsFile() {
        let scan = record()
        let first = ScanFile(scanID: scan.id, fileName: "a.jpg", origin: .captured)
        var retried = first
        retried.uploadAttempts = 3
        let downloaded = ScanFile(scanID: scan.id, fileName: "b.jpg", origin: .downloaded)
        // A file row that changes only its upload bookkeeping keeps its decoded image.
        #expect(ScanThumbnail.key(scan: scan, file: first) == ScanThumbnail.key(scan: scan, file: retried))
        #expect(ScanThumbnail.key(scan: scan, file: first) != ScanThumbnail.key(scan: scan, file: downloaded))
        // The same file at another decoded size is another image.
        #expect(
            ScanThumbnail.thumbnailKey(scan: scan, file: first, pixelHeight: 240)
                != ScanThumbnail.thumbnailKey(scan: scan, file: first, pixelHeight: 360))
    }

    // MARK: Adding, moving, deleting

    @MainActor
    @Test func addsUpToTheLimitAndSaysHowManyWereLeftOut() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let tuneID = try await makeTune(store)
        try await Commands(store: store).addScans(
            tuneID: tuneID, scans: Array(repeating: preparedScan(), count: 18), at: noon)
        let model = TuneModel(store: store, tuneID: tuneID)
        try await eventually { model.scans.scans.count == 18 }

        let picks = (0..<5).map { index in ScanPick(name: "scan \(index)") { try preparedScan() } }
        await model.scans.add(picks, via: .file)

        try await eventually { model.scans.scans.count == maxScansPerTune }
        #expect(model.scans.failure == ScanCopy.scansNotAdded(3))
        #expect(model.scans.isAdding == false)
    }

    @MainActor
    @Test func refusesAnImageOverTheSizeLimitAndNamesIt() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let tuneID = try await makeTune(store)
        let model = TuneModel(store: store, tuneID: tuneID)
        try await eventually { model.shown != nil }
        let oversized = PreparedScan(
            jpeg: Data(count: Int(BuiltInLimits.scanFileBytes) + 1), width: 1700, height: 2200)

        await model.scans.add([ScanPick(name: "page") { oversized }], via: .file)

        #expect(model.scans.failure == ScanCopy.tooLarge(["page"]))
        #expect(try await store.read { db in try ScanRecord.fetchCount(db) } == 0)
        #expect(model.scans.isAdding == false)
    }

    @MainActor
    @Test func namesAnUnreadableImageAndAddsTheRest() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let tuneID = try await makeTune(store)
        let model = TuneModel(store: store, tuneID: tuneID)
        try await eventually { model.shown != nil }

        await model.scans.add(
            [
                ScanPick(name: "first.jpg") { try preparedScan() },
                ScanPick.data(name: "broken.heic") { Data([0x00, 0x01, 0x02]) },
                ScanPick(name: "third.jpg") { try preparedScan() },
            ], via: .file)

        try await eventually { model.scans.scans.count == 2 }
        #expect(model.scans.failure == ScanCopy.unreadable(["broken.heic"]))
    }

    @MainActor
    @Test func aPickedFileAddsAScanNamedByItsFileName() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let tuneID = try await makeTune(store)
        let model = TuneModel(store: store, tuneID: tuneID)
        try await eventually { model.shown != nil }
        let picked = root.url.appending(path: "reel.jpg")
        try jpeg(width: 300, height: 400).write(to: picked)
        let missing = root.url.appending(path: "gone.png")

        await model.scans.add([ScanPick.file(picked), ScanPick.file(missing)], via: .file)

        try await eventually { model.scans.scans.count == 1 }
        let scan = try #require(model.scans.scans.first)
        #expect(scan.record.width == 300)
        #expect(scan.record.height == 400)
        #expect(scan.file?.origin == .captured)
        #expect(model.scans.failure == ScanCopy.unreadable(["gone.png"]))
    }

    @MainActor
    @Test func aMoveShowsAtOnceAndLandsInTheStore() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let tuneID = try await makeTune(store)
        let ids = try await Commands(store: store).addScans(
            tuneID: tuneID, scans: [preparedScan(), preparedScan(), preparedScan()], at: noon)
        let model = TuneModel(store: store, tuneID: tuneID)
        try await eventually { model.scans.scans.count == 3 }

        model.scans.move(from: 0, to: 2)

        #expect(model.scans.scans.map(\.id) == [ids[1], ids[2], ids[0]])
        #expect(model.scans.announcement?.text == "Scan 1 moved to 3 of 3")
        let expected = [ids[1], ids[2], ids[0]]
        try await eventually { try await store.read { db in try db.liveScanOrder(tuneID: tuneID) } == expected }
        // The replayed move retires once the store's read agrees, leaving the order as it was.
        try await eventually { model.scans.scans.map(\.id) == expected }
    }

    @MainActor
    @Test func aDeletedScanLeavesTheSection() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let tuneID = try await makeTune(store)
        let ids = try await Commands(store: store).addScans(
            tuneID: tuneID, scans: [preparedScan(), preparedScan()], at: noon)
        let model = TuneModel(store: store, tuneID: tuneID)
        try await eventually { model.scans.scans.count == 2 }

        await model.scans.delete(ids[0])

        try await eventually { model.scans.scans.map(\.id) == [ids[1]] }
        #expect(model.scans.failure == nil)
    }

    @Test func deleteSaysWhetherAScanCanComeBack() {
        let pending = record(state: ScanRecord.pendingUpload)
        let captured = Scan(
            record: pending, file: ScanFile(scanID: pending.id, fileName: "a.jpg", origin: .captured))
        #expect(ScanCopy.deleteMessage(captured) == RecordingsModel.deleteUnsyncedNote)
        let ready = record()
        let downloaded = Scan(
            record: ready, file: ScanFile(scanID: ready.id, fileName: "a.jpg", origin: .downloaded))
        #expect(ScanCopy.deleteMessage(downloaded) == RecordingsModel.deleteSyncedNote)
    }
}

extension ScanViewerModel {
    /// The scans the viewer shows, in order, or none until it shows any.
    fileprivate var shownIDs: [String] {
        if case .shown(_, let scans) = phase { scans.map(\.id) } else { [] }
    }
}

extension Database {
    fileprivate func liveScanOrder(tuneID: String) throws -> [String] {
        ScanRecord.sorted(
            try ScanRecord.filter(Column("tune_id") == tuneID && Column("deleted_at") == nil).fetchAll(self)
        ).map(\.id)
    }
}

@MainActor
struct ScanZoomSourceTests {
    @Test func theViewerClosesIntoTheThumbnailOfTheScanShowingNow() {
        let request = ScanRequest(tuneID: "t1", startIndex: 1, origin: .tune)
        #expect(ScanScreens.zoomSourceID(request, shownIndex: nil) == ScanScreens.sourceID(tuneID: "t1", index: 1))
        #expect(ScanScreens.zoomSourceID(request, shownIndex: 3) == ScanScreens.sourceID(tuneID: "t1", index: 3))
    }

    @Test func aRowOpensTheViewerWithoutAZoom() {
        let request = ScanRequest(tuneID: "t1", startIndex: 0, origin: .row)
        #expect(ScanScreens.zoomSourceID(request, shownIndex: 2) == nil)
    }
}

@MainActor
@Suite struct ScansFreePlanTests {
    @Test func scansOpenAddAndReorderOnAFreePlan() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let row = Entitlement(id: "entitlement-1", createdAt: noon, autoRenews: false, premiumQuotaBytes: 10_000)
        try await store.write { writer in try row.upsert(writer.db) }
        let tuneID = try await makeTune(store)
        let model = TuneModel(store: store, tuneID: tuneID).scans
        let tunes = ScanTunes(store: store)
        var viewed: [Int] = []
        var actions = TuneScreenActions()
        actions.viewScans = { _, index, _ in viewed.append(index) }

        await model.add((1...2).map { _ in ScanPick(name: "page") { try await preparedScan() } }, via: .file)
        try await eventually { model.scans.count == 2 && tunes.ids == [tuneID] }

        let added = model.scans.map(\.id)
        model.move(from: 0, to: 1)
        let reordered = Array(added.reversed())
        #expect(model.scans.map(\.id) == reordered)
        try await eventually { try await store.read { db in try db.liveScanOrder(tuneID: tuneID) } == reordered }

        ScansSection.open(tuneID: tuneID, index: 1, actions: actions)
        let rowAction = try #require(
            TuneRowActions.scansAction(tuneID: tuneID, tunesWithScans: tunes, origin: .row, actions: actions))
        rowAction()
        #expect(viewed == [1, 0])
    }
}
