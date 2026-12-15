import CrosstuneDesign
import SwiftUI

/// An icon-only arrow that steps through a sequence, such as years or loops. Its label names it
/// for VoiceOver and the pointer's tooltip. It dims and does nothing while `isEnabled` is false.
struct StepArrowButton: View {
    let label: String
    let systemImage: String
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(label, systemImage: systemImage)
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.icon)
        .disabled(!isEnabled)
        .help(label)
    }
}
