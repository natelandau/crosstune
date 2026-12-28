import CrosstuneCommands
import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// Asks which instrument the tunings that name none are for, says which instruments were chosen
/// without a question, and says which ones Add turns on in Settings.
struct TuningQuestion: View {
    let review: ReviewSession

    var body: some View {
        if let question = review.tuningQuestion {
            WaitingTunings(question: question, review: review)
        }
        if !review.assumedTunings.isEmpty {
            AssumedInstruments(review: review)
        }
        if !unnamed.isEmpty {
            ReviewSection {
                Text(ImportCopy.turnsOn(unnamed))
                    .foregroundStyle(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The instruments that Add turns on and that no group above names.
    private var unnamed: [String] {
        let named = review.assumedTunings.map(review.chosenInstrument) + [review.answers.looseTunings]
        return review.newlyPlayed.filter { !named.contains(.instrument($0)) }
    }
}

extension ReviewSession {
    /// What an answer is called in the question and its choices.
    func name(of answer: LooseTuningAnswer?) -> String {
        guard case .instrument(let instrument) = answer else { return ImportCopy.dontImportTunings }
        return Vocabulary.instrumentName(instrument, played: played)
    }

    /// Where the tunings that went to `assumed` with no question go now.
    fileprivate func chosenInstrument(_ assumed: InstrumentTunings) -> LooseTuningAnswer? {
        answers.changedInstruments[assumed.instrument] ?? .instrument(assumed.instrument)
    }
}

private struct WaitingTunings: View {
    let question: LooseTuningQuestion
    let review: ReviewSession

    var body: some View {
        let answer = review.answers.looseTunings
        ReviewSection {
            ReviewQuestion(
                reasons: [ImportCopy.tuningsFound(question.tuneCount)], question: ImportCopy.whichInstrument)
        }
        ReviewSection(ImportCopy.tuningsHeader(question.tuneCount), note: note(answer)) {
            ForEach(question.instruments, id: \.instrument) { choice in
                AnswerRow(isChosen: answer == .instrument(choice.instrument)) {
                    review.answerTunings(.instrument(choice.instrument))
                } label: {
                    InstrumentLabel(name: review.name(of: .instrument(choice.instrument)), tunings: choice.tunings)
                }
            }
            HStack(spacing: 8) {
                #if os(macOS)
                    MacPickGlyph(kind: other == nil ? .none : .done)
                #endif
                MenuRow(
                    ImportCopy.anotherInstrument,
                    value: other.map { review.name(of: .instrument($0)) } ?? TuneFieldLabels.notSet,
                    isSet: other != nil
                ) {
                    ForEach(others, id: \.self) { instrument in
                        AnswerToggle(
                            name: review.name(of: .instrument(instrument)), answer: .instrument(instrument),
                            chosen: answer, onChoose: review.answerTunings)
                    }
                }
            }
            AnswerRow(isChosen: answer == .dontImport) {
                review.answerTunings(.dontImport)
            } label: {
                InstrumentLabel(name: review.name(of: .dontImport), tunings: [])
            }
        }
    }

    /// The instruments that have none of the tunings.
    private var others: [String] {
        Vocabulary.instruments.filter { instrument in
            !question.instruments.contains { $0.instrument == instrument }
        }
    }

    private var other: String? { others.first { review.answers.looseTunings == .instrument($0) } }

    private func note(_ answer: LooseTuningAnswer?) -> String? {
        if let answer {
            let turnedOn = review.newlyPlayed.filter { answer == .instrument($0) }
            return turnedOn.isEmpty ? nil : ImportCopy.turnsOn(turnedOn)
        }
        let instruments = review.instrumentsWithEveryTuning
        return instruments.isEmpty
            ? ImportCopy.tuningHasNoInstrument : ImportCopy.allUseTunings(instruments, played: review.played)
    }
}

/// The instruments that were chosen without a question, each with a Change button.
private struct AssumedInstruments: View {
    let review: ReviewSession

    var body: some View {
        let assumed = review.assumedTunings
        ReviewSection(ImportCopy.tuningsHeader(assumed.reduce(0) { $0 + $1.tuneCount }), note: note(assumed)) {
            ForEach(assumed, id: \.instrument) { one in
                let chosen = review.chosenInstrument(one)
                LabeledContent {
                    Menu(ImportCopy.change) {
                        ForEach(Vocabulary.instruments, id: \.self) { instrument in
                            AnswerToggle(
                                name: review.name(of: .instrument(instrument)), answer: .instrument(instrument),
                                chosen: chosen
                            ) {
                                review.changeInstrument(one.instrument, to: $0)
                            }
                        }
                        AnswerToggle(name: review.name(of: .dontImport), answer: .dontImport, chosen: chosen) {
                            review.changeInstrument(one.instrument, to: $0)
                        }
                    }
                    .textButtonMenuAppearance()
                    .accessibilityLabel(ImportCopy.changeInstrument(one.instrument, played: review.played))
                } label: {
                    InstrumentLabel(name: review.name(of: chosen), tunings: one.tunings)
                }
            }
        }
    }

    private func note(_ assumed: [InstrumentTunings]) -> String? {
        let chosen = assumed.map(review.chosenInstrument)
        let turnedOn = review.newlyPlayed.filter { chosen.contains(.instrument($0)) }
        if assumed.allSatisfy({ review.chosenInstrument($0) == .instrument($0.instrument) }) {
            return ImportCopy.onlyInstruments(assumed.map(\.instrument), turnedOn: turnedOn)
        }
        return turnedOn.isEmpty ? nil : ImportCopy.turnsOn(turnedOn)
    }
}

/// An instrument, or Don't Import Tunings, over the tunings that go there.
private struct InstrumentLabel: View {
    let name: String
    let tunings: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .foregroundStyle(.textPrimary)
            if !tunings.isEmpty {
                Text(tunings.joined(separator: ", "))
                    .contentMask()
                    .font(PageStyle.secondary)
                    .foregroundStyle(.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// One answer in a menu. A toggle, so the menu checks the current one.
private struct AnswerToggle: View {
    let name: String
    let answer: LooseTuningAnswer
    let chosen: LooseTuningAnswer?
    let onChoose: (LooseTuningAnswer) -> Void

    var body: some View {
        Toggle(
            name,
            isOn: Binding {
                answer == chosen
            } set: { _ in
                onChoose(answer)
            }
        )
        // A menu disables an item with the switch style that a card of the Mac gives its toggles.
        .toggleStyle(.automatic)
    }
}

/// An answer that shows as a row, with a check once it is chosen.
private struct AnswerRow<Label: View>: View {
    let isChosen: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                #if os(macOS)
                    MacPickGlyph(kind: isChosen ? .done : .none)
                #endif
                label
                    .frame(maxWidth: .infinity, alignment: .leading)
                SelectionMark(.single(isChosen: isChosen))
            }
            .contentShape(.rect)
        }
        #if os(macOS)
            .buttonStyle(.macRow)
        #else
            .buttonStyle(.automatic)
        #endif
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
