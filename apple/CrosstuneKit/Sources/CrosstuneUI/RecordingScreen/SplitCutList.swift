import CrosstuneDesign
import SwiftUI

/// Every cut as a choice chip; a tap selects it, and a tap on the selected one lets it go.
struct SplitCutList: View {
    @Bindable var model: SplitModel

    var body: some View {
        if !model.state.cuts.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(model.state.identifiedCuts.enumerated(), id: \.element.id) { index, cut in
                    let time = RecordingScreenText.preciseTime(milliseconds: cut.ms - model.bounds.lowerBound)
                    Chip(.choice(isChosen: model.state.selected == index)) {
                        model.select(index)
                    } label: {
                        Text(time).monospacedDigit()
                    }
                }
            }
        }
    }
}

/// Previous cut and Next cut, each half the row. The Mac draws the system's bordered buttons.
struct SplitCutSteps: View {
    let model: SplitModel

    var body: some View {
        // Side by side when both names fit on one line, else one above the other, so a name
        // never breaks inside a word.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { buttons }
            VStack(spacing: 12) { buttons }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button(action: model.previous) {
            Text(RecordingScreenText.previousCut).frame(maxWidth: .infinity)
        }
        .buttonStyle(.tinted)
        .controlSize(.large)
        .disabled(!model.canStepPrevious)
        Button(action: model.next) {
            Text(RecordingScreenText.nextCut).frame(maxWidth: .infinity)
        }
        .buttonStyle(.tinted)
        .controlSize(.large)
        .disabled(!model.canStepNext)
    }
}
