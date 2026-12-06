#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// A drawn street map around the sample recording's place: land, two parks, a creek, main
    /// roads, and side streets, in palette colors. The walkthrough draws it rather than loading a
    /// map, so the first run needs no network.
    struct SampleMap: View {
        /// The drawing's own coordinate space, which fills the view and crops what overflows.
        static let canvas = CGSize(width: 334, height: 150)
        /// Where the pin stands, in the drawing's coordinates: where the main road crosses the
        /// side streets.
        static let pinPoint = CGPoint(x: 155, y: 68)

        /// The transform from the drawing's coordinates to a view `size`, filling it and
        /// centered, as an image set to fill would draw.
        static func fill(_ size: CGSize) -> CGAffineTransform {
            let scale = max(size.width / canvas.width, size.height / canvas.height)
            let offset = CGPoint(
                x: (size.width - canvas.width * scale) / 2, y: (size.height - canvas.height * scale) / 2)
            return CGAffineTransform(translationX: offset.x, y: offset.y).scaledBy(x: scale, y: scale)
        }

        var body: some View {
            Canvas { context, size in
                let fill = Self.fill(size)
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Palette.field))
                for park in Self.parks {
                    context.fill(park.applying(fill), with: .color(Palette.subtle(.statusKnown)))
                }
                let scale = fill.a
                context.stroke(
                    Self.creek.applying(fill), with: .color(Palette.subtle(.accent)),
                    style: StrokeStyle(lineWidth: 9 * scale, lineCap: .round))
                let roads = Self.roads.applying(fill)
                context.stroke(
                    roads, with: .color(Palette.borderStrong), style: StrokeStyle(lineWidth: 9 * scale, lineCap: .round)
                )
                context.stroke(
                    roads, with: .color(Palette.pageBackground),
                    style: StrokeStyle(lineWidth: 6 * scale, lineCap: .round))
                context.stroke(
                    Self.streets.applying(fill), with: .color(Palette.pageBackground),
                    style: StrokeStyle(lineWidth: 2.5 * scale))
            }
        }

        private static let parks: [Path] = [
            Path { path in
                path.move(to: CGPoint(x: 0, y: 18))
                path.addCurve(
                    to: CGPoint(x: 150, y: 22), control1: CGPoint(x: 60, y: 30), control2: CGPoint(x: 90, y: 8))
                path.addCurve(
                    to: CGPoint(x: 334, y: 12), control1: CGPoint(x: 210, y: 36), control2: CGPoint(x: 260, y: 40))
                path.addLine(to: CGPoint(x: 334, y: 0))
                path.addLine(to: .zero)
                path.closeSubpath()
            },
            Path { path in
                path.move(to: CGPoint(x: 210, y: 150))
                path.addCurve(
                    to: CGPoint(x: 334, y: 108), control1: CGPoint(x: 220, y: 110), control2: CGPoint(x: 270, y: 100))
                path.addLine(to: CGPoint(x: 334, y: 150))
                path.closeSubpath()
            },
        ]

        private static let creek = Path { path in
            path.move(to: CGPoint(x: -10, y: 120))
            path.addCurve(
                to: CGPoint(x: 140, y: 104), control1: CGPoint(x: 50, y: 100), control2: CGPoint(x: 90, y: 128))
            path.addCurve(
                to: CGPoint(x: 344, y: 84), control1: CGPoint(x: 190, y: 80), control2: CGPoint(x: 230, y: 70))
        }

        private static let roads = Path { path in
            path.move(to: CGPoint(x: 20, y: -5))
            path.addLine(to: CGPoint(x: 120, y: 160))
            path.move(to: CGPoint(x: -5, y: 70))
            path.addLine(to: CGPoint(x: 340, y: 70))
            path.move(to: CGPoint(x: 240, y: -5))
            path.addCurve(
                to: CGPoint(x: 260, y: 160), control1: CGPoint(x: 228, y: 50), control2: CGPoint(x: 236, y: 100))
        }

        private static let streets = Path { path in
            path.move(to: CGPoint(x: 150, y: 0))
            path.addLine(to: CGPoint(x: 150, y: 150))
            path.move(to: CGPoint(x: 170, y: 0))
            path.addLine(to: CGPoint(x: 170, y: 150))
            path.move(to: CGPoint(x: 120, y: 40))
            path.addLine(to: CGPoint(x: 230, y: 40))
            path.move(to: CGPoint(x: 130, y: 96))
            path.addLine(to: CGPoint(x: 220, y: 96))
        }
    }
#endif
