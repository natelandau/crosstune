import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// The values for every tune of the import: one status, and the list that the tunes go to. Each
/// change applies at once. A page of its own on iPhone and iPad, and a popover on the Mac.
struct SetForAllPage: View {
    let review: ReviewSession

    var body: some View {
        #if os(macOS)
            MacFormScroll {
                SetForAllFields(review: review)
            }
            .padding(.top, MacStyle.sheetMargin)
            .frame(width: MacSheetSize.formWidth)
        #else
            GroupedForm {
                SetForAllFields(review: review)
            }
        #endif
    }
}

private struct SetForAllFields: View {
    @Bindable var review: ReviewSession

    var body: some View {
        ReviewSection(
            ImportCopy.statusLabel,
            note: review.sharedStatus == nil ? ImportCopy.mixedStatus(review.rows.count) : nil
        ) {
            BulkStatusPicker(
                status: Binding {
                    review.sharedStatus.map(StatusField.chosen)
                } set: { status in
                    if let status { review.setStatusForAll(status) }
                })
        }
        ReviewSection {
            MenuRow(ImportCopy.listLabel, value: label(review.listKey), isSet: review.listKey != .none) {
                ForEach([.none, .new] + review.lists.map { ReviewSession.ListKey.existing($0.id) }, id: \.self) { key in
                    Toggle(
                        label(key),
                        isOn: Binding {
                            review.listKey == key
                        } set: { _ in
                            review.listKey = key
                        })
                }
            }
            .contentMask()
            if review.listKey == .new {
                LabeledContent(ImportCopy.listNameLabel) {
                    TextField(
                        ImportCopy.listNameLabel, text: $review.listName, prompt: Text(review.suggestedListName)
                    )
                    .contentMask()
                    .textEntry(.name)
                    .characterLimit(Vocabulary.Limits.List.name, text: $review.listName)
                    .submitLabel(.done)
                    #if os(macOS)
                        .labelsHidden()
                        .textFieldStyle(.macField)
                    #else
                        .multilineTextAlignment(.trailing)
                    #endif
                }
            }
        }
    }

    private func label(_ key: ReviewSession.ListKey) -> String {
        switch key {
        case .none: ImportCopy.noList
        case .new: ImportCopy.newList
        case .existing(let id): review.lists.first { $0.id == id }?.name ?? ""
        }
    }
}
