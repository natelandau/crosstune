import CrosstuneDesign
import SwiftUI

/// A page of the import made of ``ReviewSection``s, in each platform's form.
struct ImportForm<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        #if os(macOS)
            MacFormScroll { content }
        #else
            GroupedForm { content }
        #endif
    }
}
