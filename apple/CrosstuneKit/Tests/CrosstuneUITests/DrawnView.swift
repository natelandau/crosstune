#if os(macOS)
    import AppKit
    import SwiftUI
    import Testing
    import Vision

    /// A view as it draws in a hidden window, for tests that ask what a person can read or press. The
    /// accessibility tree holds a cut text whole, so it cannot say what shows.
    @MainActor
    struct DrawnView {
        private static let scale = 2

        private let image: NSBitmapImageRep

        /// Draws `view` in `size` as it first shows, at two pixels a point whatever the Mac's screen, since
        /// text recognition misreads small text at one.
        init(_ view: some View, size: CGSize) throws {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            let window = hiddenWindow(size: size, styleMask: [], appearance: .aqua)
            defer { window.close() }
            window.backgroundColor = .white
            window.contentView = host
            for _ in 0..<5 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: .now)
            }
            let bitmap = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(size.width) * Self.scale,
                    pixelsHigh: Int(size.height) * Self.scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            image = try #require(bitmap.retagging(with: .sRGB))
            image.size = size
            host.cacheDisplay(in: host.bounds, to: image)
        }

        /// The text that shows, its lines joined by spaces.
        func text() async throws -> String {
            try await lines().joined(separator: " ")
        }

        /// The text that shows, a line at a time. Text apart on one line reads as several.
        func lines() async throws -> [String] {
            var request = RecognizeTextRequest()
            request.usesLanguageCorrection = false
            let picture = try #require(image.cgImage)
            return try await request.perform(on: picture).compactMap { $0.topCandidates(1).first?.string }
        }

        /// The text that shows, each run with its rectangle as a share of the view, origin top left.
        func placedText() async throws -> [(text: String, frame: CGRect)] {
            var request = RecognizeTextRequest()
            request.usesLanguageCorrection = false
            let picture = try #require(image.cgImage)
            return try await request.perform(on: picture).compactMap { observation in
                guard let text = observation.topCandidates(1).first?.string else { return nil }
                let box = observation.boundingBox.cgRect
                return (text, CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height))
            }
        }

        /// The smallest rectangle around every pixel painted in `color`, in points from the top
        /// left, nil when none is.
        func bounds(of color: Color) throws -> CGRect? {
            let wanted = try #require(NSColor(color).usingColorSpace(.sRGB))
            let parts = [wanted.redComponent, wanted.greenComponent, wanted.blueComponent].map { Int($0 * 255) }
            let (columns, rows) = (image.pixelsWide, image.pixelsHigh)
            var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
            let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let picture = try #require(image.cgImage)
            let context = try #require(
                CGContext(
                    data: &pixels, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                    space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(picture, in: CGRect(x: 0, y: 0, width: columns, height: rows))
            var found: CGRect?
            for y in 0..<rows {
                for x in 0..<columns {
                    let start = (y * columns + x) * 4
                    // Color conversion and smoothing move a painted color a little.
                    guard parts.indices.allSatisfy({ abs(Int(pixels[start + $0]) - parts[$0]) < 25 }) else { continue }
                    let point = CGRect(x: x, y: y, width: 1, height: 1)
                    found = found?.union(point) ?? point
                }
            }
            let points = 1 / CGFloat(Self.scale)
            return found?.applying(CGAffineTransform(scaleX: points, y: points))
        }
    }
#endif
