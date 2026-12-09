import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// The middle of loop editing's row: the selected loop's name, or No loop, between Previous and
/// Next, which step through the loops in timeline order and No loop. While the recording has no
/// loops it keeps its room with nothing showing, so the controls around it stay put.
struct LoopSwitcher: View {
    let model: PracticeModel
    /// Why the screen cannot be used yet, which turns the arrows and the loop's actions off.
    let disabledReason: String?

    @Environment(\.spacing) private var spacing
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let label = model.switcherLabel
        HStack(spacing: spacing(8)) {
            arrow(.previous, name: PracticeText.previousLoop, systemImage: "chevron.left")
            name(label)
                .frame(maxWidth: .infinity)
            arrow(.next, name: PracticeText.nextLoop, systemImage: "chevron.right")
        }
        .frame(maxWidth: .infinity)
        .reserved(shown: label != nil)
    }

    @ViewBuilder
    private func name(_ label: String?) -> some View {
        let text = Text(label ?? PracticeText.noLoop)
            .contentMask()
            .font(.platform(.subheadline))
            // At an accessibility size a long name wraps between words rather than cut short.
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .truncationMode(.tail)
            .multilineTextAlignment(.center)
            .foregroundStyle(model.selected == nil ? .textSecondary : AnyShapeStyle(.textPrimary))
        if let selected = model.selected, let label, disabledReason == nil {
            // Reaches the loop's actions while the loop is scrolled out of the waveform, and only
            // while the screen can be used, as with the arrows.
            text.loopAccessibility(model: model, id: selected.id, name: label)
        } else {
            text
        }
    }

    private func arrow(_ direction: LoopModel.Direction, name: String, systemImage: String) -> some View {
        Button {
            model.step(direction)
        } label: {
            Label(name, systemImage: systemImage)
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.icon)
        .controlSize(.small)
        .disabled(!model.canStepLoops || disabledReason != nil)
        .help(name)
    }
}
