import CrosstuneDesign
import SwiftUI

/// Holds a piece `distance` below its place, faded out, until `isShown`, then lifts it in with
/// the shared staggered entrance at `order`. A negative `distance` holds it above its place, so
/// it settles down into it. Pieces that a timeline already spaces apart take order 0.
struct SampleRise: ViewModifier {
    var order = 0
    var distance = Motion.entranceOffset
    let isShown: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .offset(y: isShown || reduceMotion ? 0 : distance)
            .opacity(isShown ? 1 : 0)
            .animation(Motion.staggered(order, reduceMotion: reduceMotion), value: isShown)
    }
}
