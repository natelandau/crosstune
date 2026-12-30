import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// Asks whether the rows that share a name with a catalog tune or an earlier row are the same tune.
struct SameNameQuestions: View {
    let review: ReviewSession
    /// The key of the row whose check VoiceOver is on, for a page whose list leaves these rows out:
    /// each whole row then shows over its question. Nil shows only its title.
    var focusedCheck: AccessibilityFocusState<String?>.Binding?

    var body: some View {
        let questions = review.questionsHardToReadFirst
        if !questions.isEmpty {
            let places = review.rowPlaces
            ReviewSection {
                ReviewQuestion(reasons: review.sameNameReasons(for: questions), question: ImportCopy.sameNameQuestion)
                ImportHelp(label: ImportCopy.howMergingWorks, destination: ImportCopy.mergeHelpURL)
            }
            ReviewRowsSection(
                ImportCopy.sameNameHeader(questions.count),
                items: questions.compactMap { review.sameNameEntry($0, places: places) },
                heading: questions.count > 1 ? answersForAll : nil
            ) { entry in
                VStack(alignment: .leading, spacing: 8) {
                    if let focusedCheck {
                        FoundTuneRow(
                            shown: review.shownTune(entry.row), showsDetails: false, review: review,
                            focusedCheck: focusedCheck
                        )
                        .equatable()
                    } else {
                        Text(entry.row.trimmedTitle)
                            .contentMask()
                            .font(PageStyle.body.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    SameNameAnswers(entry: entry) { answer($0, row: entry.row.key) }
                        .equatable()
                }
            }
        }
    }

    private var answersForAll: some View {
        ActionButtonRow {
            Button(ImportCopy.mergeAll, action: review.mergeAll)
            Button(ImportCopy.keepBothForAll, action: review.keepBothForAll)
        }
        .buttonStyle(.tinted)
        // Else the line under the row starts at the label of the first button.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    /// Answers, then tells VoiceOver what the answer does, which shows away from the button.
    private func answer(_ answer: SameNameAnswer, row: String) {
        review.answer(answer, row: row)
        guard let question = review.questions.first(where: { $0.row == row }),
            let entry = review.sameNameEntry(question, places: review.rowPlaces), let note = entry.note
        else { return }
        AccessibilityNotification.Announcement("\(entry.name): \(note)").post()
    }
}

extension ReviewSession {
    /// The questions in the order that the page asks them. The person checks the tunes that are hard
    /// to read before the others.
    var questionsHardToReadFirst: [SameNameQuestion] {
        let hardToRead = Set(rows.filter(\.tune.hardToRead).map(\.key))
        return questions.filter { hardToRead.contains($0.row) } + questions.filter { !hardToRead.contains($0.row) }
    }

    /// Says how many of the rows share a name with a catalog tune, and how many only with each other.
    func sameNameReasons(for questions: [SameNameQuestion]) -> [String] {
        let inList = questions.filter { question in
            question.candidates.allSatisfy { if case .list = $0 { true } else { false } }
        }
        let inCatalog = questions.count - inList.count
        return [
            inCatalog > 0 ? ImportCopy.sameNameInCatalog(inCatalog) : nil,
            inList.isEmpty ? nil : sameNameReason(inList: inList),
        ].compactMap(\.self)
    }

    private func sameNameReason(inList questions: [SameNameQuestion]) -> String {
        // Each later track with a name asks about the first one that has it.
        let isOneName = Set(questions.map { $0.candidates.first?.id }).count == 1
        return playlistService != nil && isOneName
            ? ImportCopy.tracksWithSameName(questions.count + 1) : ImportCopy.sameNameInList(questions.count)
    }
}

/// The tunes that one question compares, its answers, and what the chosen answer does.
private struct SameNameAnswers: View, Equatable {
    let entry: SameNameEntry
    let onAnswer: (SameNameAnswer) -> Void

    nonisolated static func == (before: Self, after: Self) -> Bool { before.entry == after.entry }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                line(entry.ownLine)
                ForEach(entry.candidateLines) { line($0) }
            }
            ActionButtonRow {
                MergeButton(entry: entry, onAnswer: onAnswer)
                Button(ImportCopy.keepBoth) { onAnswer(.keepBoth) }
                    .chosenAnswer(entry.keepsBoth)
                    .accessibilityLabel(ImportCopy.keepBoth(entry.name))
                    .accessibilityHint(entry.keepsBoth ? entry.note ?? "" : "")
                    .contentMask()
            }
            if let note = entry.note {
                Text(note)
                    .contentMask()
                    .font(PageStyle.secondary)
                    .foregroundStyle(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ line: SameNameEntry.Line) -> some View {
        // Side by side while both fit on one line, and one over the other in large text.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) { lineParts(line) }
            VStack(alignment: .leading, spacing: 0) { lineParts(line) }
        }
        .font(PageStyle.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(line.isChosen ? .isSelected : [])
    }

    @ViewBuilder private func lineParts(_ line: SameNameEntry.Line) -> some View {
        Text(line.label)
            .foregroundStyle(.textSecondary)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(line.text)
                .contentMask()
                .fontWeight(line.isChosen ? .semibold : nil)
                .foregroundStyle(.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if line.isChosen {
                Image(systemName: "checkmark")
                    .foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Merges the row with its one match, or asks which match when it has several.
private struct MergeButton: View {
    let entry: SameNameEntry
    let onAnswer: (SameNameAnswer) -> Void

    @State private var isChoosing = false

    var body: some View {
        let candidates = entry.candidateLines
        Button(ImportCopy.merge) {
            if candidates.count == 1 { onAnswer(.merge(with: candidates[0].id)) } else { isChoosing = true }
        }
        .chosenAnswer(entry.isMerged)
        .accessibilityLabel(ImportCopy.merge(entry.name))
        .accessibilityHint(entry.isMerged ? entry.note ?? "" : "")
        .contentMask()
        .popover(isPresented: $isChoosing, arrowEdge: PageStyle.popoverArrowEdge) {
            MergeChoices(candidates: candidates) { id in
                isChoosing = false
                onAnswer(.merge(with: id))
            }
        }
    }
}

/// The matches of a row that has several. A dialog would cut their details, which tell them apart.
private struct MergeChoices: View {
    let candidates: [SameNameEntry.Line]
    let onChoose: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(ImportCopy.mergeWithWhich)
                    .font(PageStyle.sectionHeading)
                    .accessibilityAddTraits(.isHeader)
                ForEach(candidates) { candidate in
                    Button {
                        onChoose(candidate.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(candidate.label)
                                .font(PageStyle.secondary)
                                .foregroundStyle(.textSecondary)
                            Text(candidate.text)
                                .contentMask()
                                .font(PageStyle.body)
                                .foregroundStyle(.textPrimary)
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: minimumTapTarget, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.labelOnly)
                    .accessibilityAddTraits(candidate.isChosen ? .isSelected : [])
                }
            }
            .padding(PageStyle.startCardPadding)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(idealWidth: PageStyle.keyPopoverWidth)
        .presentationDetents([.medium, .large])
    }
}

extension View {
    /// Draws an answer's button as chosen or not, and says so to VoiceOver.
    fileprivate func chosenAnswer(_ isChosen: Bool) -> some View {
        buttonStyle(LibraryButtonStyle(isChosen ? .filled : .tinted))
            .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
