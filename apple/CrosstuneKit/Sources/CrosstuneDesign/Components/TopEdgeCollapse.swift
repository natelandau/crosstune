#if os(iOS)
    import SwiftUI

    extension AnyTransition {
        /// A view arriving or leaving in place, such as a tip or a row's banner: its bottom edge
        /// moves with the views below it as they make room or close up, so it never sits over them.
        package static var topEdgeCollapse: AnyTransition { AnyTransition(TopEdgeCollapse()) }
    }

    package struct TopEdgeCollapse: Transition {
        package func body(content: Content, phase: TransitionPhase) -> some View {
            content.modifier(Appearance(isIdentity: phase.isIdentity))
        }

        /// The view drawn in full, or collapsed to its top edge and faded out. Use it on its own
        /// where a list, not a transition, moves the views around it.
        package struct Appearance: ViewModifier {
            let isIdentity: Bool

            package init(isIdentity: Bool) { self.isIdentity = isIdentity }

            package func body(content: Content) -> some View {
                content
                    .mask(alignment: .top) {
                        Rectangle().scaleEffect(x: 1, y: isIdentity ? 1 : 0, anchor: .top)
                    }
                    .opacity(isIdentity ? 1 : 0)
            }
        }
    }
#endif
