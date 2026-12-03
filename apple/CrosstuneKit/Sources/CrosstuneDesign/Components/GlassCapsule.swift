import SwiftUI

/// Liquid Glass in a capsule, or a thick material where glass cannot be drawn.
package struct GlassCapsule: ViewModifier {
    private let shape: AnyShape

    /// - Parameter cornerRadius: A rounded rectangle's, for content too tall for a capsule's ends.
    package init(cornerRadius: CGFloat? = nil) {
        shape = cornerRadius.map { AnyShape(.rect(cornerRadius: $0)) } ?? AnyShape(.capsule)
    }

    @Environment(\.drawsGlass) private var drawsGlass

    package func body(content: Content) -> some View {
        if drawsGlass {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(.thickMaterial, in: shape)
                .elevation(.float)
        }
    }
}
