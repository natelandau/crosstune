import CrosstuneDesign
import SwiftUI

/// A link to a page of the public help, so the rules live in one place.
struct ImportHelp: View {
    let label: String
    let destination: URL

    var body: some View {
        #if os(macOS)
            Link(label, destination: destination)
                .buttonStyle(.text)
        #else
            Link(label, destination: destination)
                // The text color of the page around it would reach the link.
                .foregroundStyle(Palette.accent)
        #endif
    }
}
