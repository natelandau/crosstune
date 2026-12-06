#if os(iOS)
    import SwiftUI

    /// A map pin: a teardrop whose tip marks the place, with a hole near its top.
    struct MapPinShape: Shape {
        func path(in rect: CGRect) -> Path {
            // Drawn on a 24 by 30 grid, then fitted to `rect`.
            let grid = CGSize(width: 24, height: 30)
            var pin = Path()
            pin.move(to: CGPoint(x: 12, y: 29))
            pin.addCurve(to: CGPoint(x: 21, y: 13), control1: CGPoint(x: 12, y: 29), control2: CGPoint(x: 21, y: 20.6))
            pin.addArc(
                center: CGPoint(x: 12, y: 13), radius: 9, startAngle: .zero, endAngle: .degrees(180), clockwise: true)
            pin.addCurve(to: CGPoint(x: 12, y: 29), control1: CGPoint(x: 3, y: 20.6), control2: CGPoint(x: 12, y: 29))
            pin.closeSubpath()
            pin.addEllipse(in: CGRect(x: 12 - 3.4, y: 12.5 - 3.4, width: 6.8, height: 6.8))
            let fit = CGAffineTransform(translationX: rect.minX, y: rect.minY)
                .scaledBy(x: rect.width / grid.width, y: rect.height / grid.height)
            return pin.applying(fit)
        }
    }
#endif
