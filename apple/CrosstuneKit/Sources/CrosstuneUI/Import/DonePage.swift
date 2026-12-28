import CrosstuneDesign
import SwiftUI

/// Says that the import is done. The Mac has the page's buttons in the sheet's footer.
struct DonePage: View {
    let model: ImportModel
    let added: Int

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: glyphSize))
                    .foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)
                Text(ImportCopy.tunesAdded(added))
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
            Button(ImportCopy.importAnotherList, action: model.importAnotherList)
                .buttonStyle(.filled)
        } secondary: {
            Button(RecordSheetModel.done, action: model.requestClose)
                .buttonStyle(.text)
        }
        .onAppear {
            AccessibilityNotification.Announcement(ImportCopy.tunesAdded(added)).post()
        }
    }

    @ScaledMetric private var glyphSize: CGFloat = 48
}
