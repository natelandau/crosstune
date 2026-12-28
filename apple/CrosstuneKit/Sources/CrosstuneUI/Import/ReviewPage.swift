import CrosstuneCommands
import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// Shows every tune that a source gave, to check before Add.
struct ReviewPage: View {
    let failure: String?
    @Bindable var review: ReviewSession

    #if os(macOS)
        var body: some View {
            MacFormScroll {
                if let failure {
                    FailureText(failure)
                        .contentMask()
                }
                MacFormSection(ImportCopy.statusLabel, card: false) {
                    StatusPicker(status: $review.defaultStatus)
                }
                MacFormSection {
                    MacPopUp(
                        ImportCopy.listLabel, selection: $review.listKey,
                        options: [ReviewSession.ListKey.none, .new] + review.lists.map { .existing($0.id) },
                        label: listLabel, isSet: review.listKey != .none
                    )
                    .contentMask()
                    if review.listKey == .new {
                        TextField(
                            ImportCopy.listNameLabel, text: $review.listName, prompt: Text(ImportCopy.listNameLabel)
                        )
                        .contentMask()
                        .textEntry(.name)
                        // The prompt names the field, which a grouped form would name again.
                        .labelsHidden()
                        .textFieldStyle(.macField)
                        .characterLimit(Vocabulary.Limits.List.name, text: $review.listName)
                    }
                }
                ForEach(notes, id: \.self) { note in
                    Text(note)
                        .font(MacStyle.secondary)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if review.showsHelp {
                    ImportHelp(label: ImportCopy.whatCanIPaste, destination: ImportCopy.helpURL)
                }
                if !review.rows.isEmpty {
                    MacFormSection {
                        ForEach(review.rows) { row in
                            ImportReviewRow(row: row, review: review)
                        }
                    }
                }
            }
        }

        private func listLabel(_ key: ReviewSession.ListKey) -> String {
            switch key {
            case .none: ImportCopy.noList
            case .new: ImportCopy.newList
            case .existing(let id): review.lists.first { $0.id == id }?.name ?? ""
            }
        }
    #else
        var body: some View {
            GroupedForm {
                if let failure {
                    Section {
                        FailureText(failure)
                            .contentMask()
                    }
                }
                // Status is a segmented control, so it sits apart from the card of rows below it.
                Section(ImportCopy.statusLabel) {
                    StatusPicker(status: $review.defaultStatus)
                }
                Section {
                    Picker(ImportCopy.listLabel, selection: $review.listKey) {
                        Text(ImportCopy.noList).tag(ReviewSession.ListKey.none)
                        Text(ImportCopy.newList).tag(ReviewSession.ListKey.new)
                        ForEach(review.lists) { option in
                            Text(option.name)
                                .contentMask()
                                .tag(ReviewSession.ListKey.existing(option.id))
                        }
                    }
                    .contentMask()
                    if review.listKey == .new {
                        TextField(
                            ImportCopy.listNameLabel, text: $review.listName, prompt: Text(ImportCopy.listNameLabel)
                        )
                        .contentMask()
                        .textEntry(.name)
                        .characterLimit(Vocabulary.Limits.List.name, text: $review.listName)
                    }
                }
                ForEach(notes, id: \.self) { note in
                    Section {
                        Text(note)
                            .foregroundStyle(.textSecondary)
                    }
                }
                if review.showsHelp {
                    Section {
                        ImportHelp(label: ImportCopy.whatCanIPaste, destination: ImportCopy.helpURL)
                    }
                }
                if !review.rows.isEmpty {
                    Section {
                        ForEach(review.rows) { row in
                            ImportReviewRow(row: row, review: review)
                        }
                    }
                }
            }
        }
    #endif

    /// What to know about the whole import before Add.
    private var notes: [String] {
        var notes: [String] = []
        if review.rows.isEmpty { notes.append(ImportCopy.noTunesFound) }
        if review.dropped > 0 { notes.append(ImportCopy.overLimitNote) }
        if !review.newlyPlayed.isEmpty { notes.append(ImportCopy.turnsOn(review.newlyPlayed)) }
        return notes
    }
}

/// One tune: its check, its title to edit, and what Add stores with it.
private struct ImportReviewRow: View {
    let row: ReviewRow
    let review: ReviewSession

    var body: some View {
        let text = ReviewRowText(row: row, isInCatalog: review.isInCatalog(row), played: review.played)
        let editedTitle = Binding {
            row.tune.title
        } set: {
            review.setTitle($0, row: row.key)
        }
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            IncludedCheck(
                label: ImportCopy.include(row.hasTitle ? row.trimmedTitle : row.tune.source),
                isOn: Binding {
                    row.included
                } set: {
                    review.setIncluded($0, row: row.key)
                })
            VStack(alignment: .leading, spacing: 2) {
                TextField(TuneFieldLabels.title, text: editedTitle, prompt: Text(TuneFieldLabels.title))
                    .contentMask()
                    .textEntry(.name)
                    .labelsHidden()
                    #if os(macOS)
                        .textFieldStyle(.macField)
                    #endif
                    .characterLimit(Vocabulary.Limits.Tune.title, text: editedTitle)
                ForEach([text.notes, text.values, text.notImported].compactMap(\.self), id: \.self) { line in
                    Text(line)
                        .contentMask()
                        .font(.platform(.footnote))
                        .foregroundStyle(.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Whether a tune is added: the Mac's checkbox, or a selection mark in a full touch target.
private struct IncludedCheck: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        #if os(macOS)
            Toggle(label, isOn: $isOn)
                .contentMask()
                .labelsHidden()
                .toggleStyle(.macCheckbox)
        #else
            Button {
                isOn.toggle()
            } label: {
                ZStack {
                    // Gives the mark the body text's baseline, so it lines up with the title.
                    Text(verbatim: " ").hidden()
                    SelectionMark(.multiple(isOn: isOn))
                }
                .frame(minWidth: minimumTapTarget, minHeight: minimumTapTarget)
                .contentShape(.rect)
            }
            .buttonStyle(.labelOnly)
            .accessibilityRepresentation {
                Toggle(label, isOn: $isOn)
            }
            .contentMask()
        #endif
    }
}
