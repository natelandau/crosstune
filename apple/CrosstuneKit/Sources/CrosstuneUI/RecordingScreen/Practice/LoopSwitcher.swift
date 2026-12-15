import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// The leading part of loop mode's row: the selected loop's name, No loop, or No loops yet,
/// between Previous and Next, which step through the loops in timeline order and No loop and
/// show only while the recording has loops.
struct LoopSwitcher: View {
    let model: PracticeModel
    /// Why the screen cannot be used yet, which turns the arrows and the loop's actions off.
    let disabledReason: String?

    @Environment(\.spacing) private var spacing
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let label = model.switcherLabel
        HStack(spacing: spacing(8)) {
            if model.hasLoops {
                arrow(.previous, name: PracticeText.previousLoop, systemImage: "chevron.left")
            }
            ZStack {
                // Asks the row for room by the switcher's own words rather than the loop's name,
                // so stepping between loops never restacks the row; a long name is cut short.
                styled(Text(PracticeText.noLoopsYet))
                    .hidden()
                name(label)
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
            }
            if model.hasLoops {
                arrow(.next, name: PracticeText.nextLoop, systemImage: "chevron.right")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func styled(_ text: some View) -> some View {
        text
            .font(.platform(.subheadline))
            // At an accessibility size a long name wraps between words rather than cut short.
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .truncationMode(.tail)
            .multilineTextAlignment(.center)
    }

    @ViewBuilder
    private func name(_ label: String) -> some View {
        let text = styled(Text(label).contentMask())
            .foregroundStyle(model.selected == nil ? .textSecondary : AnyShapeStyle(.textPrimary))
        if let selected = model.selected, disabledReason == nil {
            // Reaches the loop's actions while the loop is scrolled out of the waveform, and only
            // while the screen can be used, as with the arrows.
            text.loopAccessibility(model: model, id: selected.id, name: label)
        } else {
            text
        }
    }

    private func arrow(_ direction: LoopModel.Direction, name: String, systemImage: String) -> some View {
        StepArrowButton(
            label: name, systemImage: systemImage, isEnabled: model.canStepLoops && disabledReason == nil
        ) {
            model.step(direction)
        }
        .controlSize(.small)
    }
}
