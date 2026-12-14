#if os(macOS)
    import AppKit
    import CrosstuneCommands
    import CrosstuneDesign
    import CrosstuneStore
    import Foundation
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    @MainActor
    struct MacSurfacePolishTests {
        /// Whether `view`, drawn `width` wide with nothing over it, paints anything in its last
        /// `trailing` points.
        private func drawsInTrailingEdge(_ view: some View, width: CGFloat, trailing: CGFloat) throws -> Bool {
            try trailingInk(view, width: width, trailing: trailing) != nil
        }

        /// The rows `view` paints in its last `trailing` points, and its height, drawn `width` wide.
        private func trailingInk(
            _ view: some View, width: CGFloat, trailing: CGFloat, sourceLocation: SourceLocation = #_sourceLocation
        ) throws
            -> (top: Int, bottom: Int, height: Int)?
        {
            let renderer = ImageRenderer(content: view.frame(width: width))
            renderer.scale = 1
            let image = try #require(renderer.cgImage, sourceLocation: sourceLocation)
            let (columns, rows) = (image.width, image.height)
            var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
            let context = try #require(
                CGContext(
                    data: &pixels, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                sourceLocation: sourceLocation)
            context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
            let start = columns - Int(trailing)
            let inked = (0..<rows).filter { row in
                (start..<columns).contains { pixels[(row * columns + $0) * 4 + 3] > 0 }
            }
            guard let top = inked.first, let bottom = inked.last else { return nil }
            return (top, bottom, rows)
        }

        /// A list row's play shows at rest, as on iPhone, iPad, and the web.
        @Test func listRowPlayShowsWithNothingOverIt() throws {
            let sample = SampleCatalog.entries[0]
            let entry = bareListEntry(tune: sample.tune, userTune: sample.userTune)
            let item = sampleRecordingItem()
            let slot = RowSlotMetrics.baseWidth
            let play = ListRowPlayButton(entry: entry, action: .play(item), listID: "l1")
            #expect(try drawsInTrailingEdge(play, width: slot, trailing: slot))
            let empty = ListRowPlayButton(entry: entry, action: nil, listID: "l1")
            #expect(try drawsInTrailingEdge(empty, width: slot, trailing: slot) == false)
        }

        /// A list's tune row draws its key and play the same on every platform: the row keeps its
        /// key, and play sits after it outside any Mac-only branch.
        @Test func listRowDrawsPlayOnEveryPlatform() throws {
            let text = SourceScan.withoutComments(
                try SourceScan.text(at: SourceScan.url(of: "Lists/ListScreen.swift")))
            #expect(SourceScan.macCompiled(text).contains("ListRowPlayButton(entry: entry"))
            #expect(SourceScan.iOSCompiled(text).contains("ListRowPlayButton(entry: entry"))
            #expect(SourceScan.macOSRegions(of: text).contains("ListRowPlayButton(") == false)
            #expect(text.contains("onHover") == false)
        }

        /// A media row's play and download glyphs show at rest, as on iPhone, iPad, and the web.
        @Test(arguments: [MediaGlyph.play, .download])
        func mediaRowGlyphShowsWithNothingOverIt(glyph: MediaGlyph) throws {
            let slot = RowSlotMetrics.baseWidth
            let row = MediaRow(
                glyph: glyph, title: "Recording 1", secondLine: .text("1:02"), actionLabel: "Play", action: {})
            #expect(try drawsInTrailingEdge(row, width: 320, trailing: slot))
            let bare = MediaRow(
                glyph: .none, title: "Recording 1", secondLine: .text("1:02"), actionLabel: "Play", action: {})
            #expect(try drawsInTrailingEdge(bare, width: 320, trailing: slot) == false)
        }
    }
#endif
