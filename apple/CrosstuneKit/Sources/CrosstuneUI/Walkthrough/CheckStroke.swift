#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// A check mark's stroke, from its short arm to the tip of its long arm.
    struct CheckStroke: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.6))
                path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.35, y: rect.maxY - rect.height * 0.1))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.1))
            }
        }
    }
#endif
