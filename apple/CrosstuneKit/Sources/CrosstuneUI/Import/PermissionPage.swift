import CrosstuneDesign
import SwiftUI

/// Asks before photos or a pasted list go to be read with AI. The Mac has the page's buttons in the
/// sheet's footer.
struct PermissionPage: View {
    let permission: ImportPage.Permission
    let model: ImportModel
    let returnKey: HeldReturnKey

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(question)
                    .font(PageStyle.sectionHeading)
                    .accessibilityAddTraits(.isHeader)
                ForEach(paragraphs, id: \.self) { Text($0) }
                if let limit = model.reads.allowance?.limit {
                    Text(ImportCopy.freePlanReads(limit))
                }
                Text(ImportCopy.under18)
                ImportHelp(label: PlanText.privacyPolicy, destination: URL(string: PlanText.privacyURL)!)
            }
            .font(PageStyle.body)
            .foregroundStyle(.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(macOS)
                .padding(.horizontal, MacStyle.sheetMargin)
                .padding(.vertical, PageStyle.pageMargin)
            #else
                .padding(PageStyle.pageMargin)
            #endif
        }
        .scrollBounceBehavior(.basedOnSize)
        .sheetActions {
            Button(ImportCopy.allowAndContinue, action: allow)
                .disabled(model.isReading)
        } secondary: {
            Button(ImportCopy.notNow, action: model.declineAI)
                .disabled(!model.canDeclineAI)
        }
    }

    private var question: String {
        switch permission {
        case .photos: ImportCopy.photosQuestion
        case .text, .textFile: ImportCopy.textQuestion
        }
    }

    private var paragraphs: [String] {
        switch permission {
        case .photos: ImportCopy.photosPermission
        case .text, .textFile: ImportCopy.textPermission
        }
    }

    private func allow() {
        let isStrayPress = returnKey.isStrayPress
        Task { await model.allowAI(isStrayPress: isStrayPress) }
    }
}
