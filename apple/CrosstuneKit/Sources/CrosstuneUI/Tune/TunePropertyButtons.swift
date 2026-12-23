import CrosstuneCommands
import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// One button under a tune's title: the menu it opens, its label, and the value it shows.
struct PropertyButton: Hashable, Sendable, Identifiable {
    let id: PropertyMenuKind
    /// The attribute's name: what an empty button reads, and how VoiceOver names the button.
    let label: String
    /// Nil while the tune holds no value, so the button offers to add one.
    let value: String?
    /// The instrument a set tuning button names before its value, nil where the value reads alone.
    var instrument: String?

    var isEmpty: Bool { value == nil }
}

/// The buttons under a tune's title that change its status, type, time signature, genre, and
/// tunings in place. Each opens a menu that saves the item picked; an Other item opens the field's
/// editor. Status always shows, and every other button only once its field is set, except on the
/// page that opens as a tune is added, which offers a dashed empty tuning for each instrument the
/// musician plays. A one-time tip under them says what they do. A refused write from one of them
/// says so under them.
///
/// The buttons belong to `model`'s tune: a new tune tears them down, so an open editor saves to
/// the tune it was opened for, through that tune's own model.
struct TunePropertyButtons: View {
    let model: TuneModel
    let detail: TuneDetail

    @State private var tip = TipPresence.hidden

    /// Status, then type, time signature, and genre where set, then a tuning with its capo for
    /// each instrument the tune holds one for, and with `offersEmptyTunings` for each other
    /// instrument the musician plays.
    nonisolated static func buttons(for detail: TuneDetail, offersEmptyTunings: Bool) -> [PropertyButton] {
        let tune = detail.tune
        func button(_ id: PropertyMenuKind, _ label: String, _ value: String?) -> PropertyButton {
            PropertyButton(id: id, label: label, value: value?.isEmpty == false ? value : nil)
        }
        let setFields = [
            button(.field(.tuneType), TuneFieldLabels.tuneType, tune.tuneType),
            button(.field(.timeSignature), TuneFieldLabels.timeSignature, tune.timeSignature),
            button(.field(.genre), TuneFieldLabels.genre, tune.genre),
        ].filter { !$0.isEmpty }
        let instruments = TuneFormModel.tuningInstruments(
            offersEmptyTunings ? detail.instruments : [], tunings: tune.tunings)
        let tunings = instruments.map { instrument in
            let value = tuningDisplay(tune.tunings, instrument: instrument)
            // Two instruments can share a tuning's name, so only the one instrument played goes unnamed.
            let namesInstrument = instruments.count > 1 || detail.instruments != [instrument]
            return PropertyButton(
                id: .tuning(instrument), label: TuneFieldLabels.tuning(instrument, played: detail.instruments),
                value: value,
                instrument: namesInstrument && value != nil
                    ? Vocabulary.instrumentName(instrument, played: detail.instruments) : nil)
        }
        return [button(.field(.status), TuneFieldLabels.status, StatusStyle.label(detail.userTune.status))] + setFields
            + tunings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlowLayout(spacing: 8, lineSpacing: PageStyle.tokenLineGap(8)) {
                ForEach(Self.buttons(for: detail, offersEmptyTunings: model.isNew)) { button in
                    PropertyMenuButton(model: model, detail: detail, button: button)
                }
            }
            if let failure = model.failure(at: .attributes) {
                FailureText(failure)
            }
            #if os(iOS)
                if tip.isShown {
                    AppTipView(tip: TuneDetailsTip())
                        .transition(.topEdgeCollapse)
                }
            #endif
        }
        .claimsTip(TuneDetailsTip(), presence: $tip)
        .id(model.tuneID)
    }
}

/// One button under the title, which opens its property's menu.
private struct PropertyMenuButton: View {
    let model: TuneModel
    let detail: TuneDetail
    let button: PropertyButton

    var body: some View {
        TunePropertyMenu(
            kind: button.id, detail: detail, style: .button, name: button.label, value: button.value,
            write: model.write
        ) {
            PropertyButtonFace(value: button.value, name: button.label) {
                switch button.id {
                case .field(.status):
                    StatusDot(detail.userTune.status)
                case .tuning:
                    if let instrument = button.instrument {
                        Text(instrument)
                            .foregroundStyle(.textSecondary)
                    }
                case .field:
                    EmptyView()
                }
            }
        }
    }
}
