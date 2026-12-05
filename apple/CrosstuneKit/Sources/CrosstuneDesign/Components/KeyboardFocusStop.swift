import SwiftUI

extension View {
    /// Makes a view that draws its own content, such as a grid the arrow keys move through, one
    /// keyboard focus stop: with the Mac ring in `shape` on the Mac, and the system's focus
    /// elsewhere.
    package func keyboardFocusStop(shape: some InsettableShape) -> some View {
        modifier(KeyboardFocusStop(shape: shape))
    }
}

private struct KeyboardFocusStop<S: InsettableShape>: ViewModifier {
    let shape: S

    #if !os(macOS)
        @FocusState private var focused: Bool
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
            content.macFocusStop(shape: shape)
        #else
            content
                .focusable()
                .focused($focused)
        #endif
    }
}
