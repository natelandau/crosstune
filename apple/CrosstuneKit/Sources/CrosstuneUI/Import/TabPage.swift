import CrosstuneDesign
import SwiftUI

/// Asks which tab of an Excel file to import.
struct TabPage: View {
    let model: ImportModel

    var body: some View {
        if let workbook = model.workbook {
            ImportForm {
                ReviewSection {
                    HStack(spacing: 12) {
                        ReviewQuestion(
                            reasons: [ImportCopy.tabs(workbook.tabs.count, inFile: workbook.name)],
                            question: ImportCopy.tabsNote
                        )
                        .contentMask()
                        if model.isReading { SourceReadProgress(label: ImportCopy.readingFile) }
                    }
                }
                ReviewSection {
                    ForEach(workbook.tabs) { ImportTabRow(tab: $0, model: model) }
                }
            }
        }
    }
}

private struct ImportTabRow: View {
    let tab: FoundWorkbook.Tab
    let model: ImportModel

    var body: some View {
        DisclosureRowButton(action: choose) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tab.name)
                    .contentMask()
                    .font(PageStyle.body)
                Text(ImportCopy.rows(tab.rowCount))
                    .font(PageStyle.secondary)
                    .foregroundStyle(.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .dimmedWhenDisabled(tab.isBlank)
        .contentMask()
    }

    private func choose() {
        Task { await model.chooseTab(tab) }
    }
}
