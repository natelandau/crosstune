import CrosstuneDesign
import SwiftUI

/// Says that the import is done, and what it did. The Mac has the page's buttons in the sheet's
/// footer.
struct DonePage: View {
    let added: Int
    let merged: Int
    let close: () -> Void
    let importAnotherList: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: glyphSize))
                    .foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)
                Text(result)
                    .font(PageStyle.sectionHeading)
                    .accessibilityAddTraits(.isHeader)
                Text(ImportCopy.importAnotherNote)
                    .font(PageStyle.secondary)
                    .foregroundStyle(.textSecondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .sheetActions {
            Button(ImportCopy.importAnotherList, action: importAnotherList)
                .buttonStyle(.filled)
        } secondary: {
            Button(RecordSheetModel.done, action: close)
                .buttonStyle(.text)
        }
        .onAppear {
            AccessibilityNotification.Announcement(result).post()
        }
    }

    private var result: String { ImportCopy.done(added: added, merged: merged) }

    @ScaledMetric private var glyphSize = PageStyle.doneSymbolSize
}
