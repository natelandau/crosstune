import CrosstuneDesign
import SwiftUI

/// Asks before photos or a pasted list go to be read with AI. The Mac has the page's buttons in the
/// sheet's footer.
struct PermissionPage: View {
    let permission: ImportPage.Permission
    let model: ImportModel
    let returnKey: HeldReturnKey

    @Environment(\.spacing) private var spacing
    @ScaledMetric private var symbolWidth: CGFloat = 20

    var body: some View {
        // A short page drops the icon first, then scrolls.
        ViewThatFits(in: .vertical) {
            content(showsIcon: true)
            content(showsIcon: false)
            ScrollView {
                content(showsIcon: false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheetActions {
            Button(ImportCopy.allowAndContinue, action: allow)
                .disabled(model.isReading)
        } secondary: {
            Button(ImportCopy.notNow, action: model.declineAI)
                .disabled(!model.canDeclineAI)
        }
    }

    private func content(showsIcon: Bool) -> some View {
        VStack(alignment: .leading, spacing: spacing(12)) {
            if showsIcon {
                ImportSourceIcon(symbol: symbol, isLarge: true)
                    .padding(.bottom, spacing(4))
            }
            Text(question)
                .font(.platform(.title2).bold())
                .accessibilityAddTraits(.isHeader)
            Text(reason)
                .font(PageStyle.lead)
            factsCard
                .padding(.top, spacing(6))
            ImportHelp(label: PlanText.privacyPolicy, destination: URL(string: PlanText.privacyURL)!)
                .font(PageStyle.body)
        }
        .foregroundStyle(.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: PageStyle.questionMaxWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
        #if os(macOS)
            .padding(.horizontal, MacStyle.sheetMargin)
        #else
            .padding(.horizontal, PageStyle.pageMargin)
        #endif
        .padding(.vertical, 12)
    }

    private var factsCard: some View {
        AttributesGroup(separatorInset: 0) {
            ForEach(facts, id: \.text) { fact in
                HStack(spacing: 12) {
                    Image(systemName: fact.symbol)
                        .foregroundStyle(.textSecondary)
                        .frame(width: symbolWidth)
                        .accessibilityHidden(true)
                    Text(fact.text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PageStyle.attributesCardInset)
                .padding(.vertical, spacing(10))
            }
        }
        .font(.platform(.callout))
        .overlay {
            RoundedRectangle(cornerRadius: PageStyle.attributesCardRadius)
                .strokeBorder(Palette.border)
        }
    }

    private var symbol: String {
        switch permission {
        case .photos: ImportSourceIcon.photos
        case .text: ImportSourceIcon.paste
        case .textFile: ImportSourceIcon.file
        }
    }

    private var question: String {
        switch permission {
        case .photos: ImportCopy.photosQuestion
        case .text, .textFile: ImportCopy.textQuestion
        }
    }

    private var reason: String {
        switch permission {
        case .photos: ImportCopy.photosPermissionReason
        case .text, .textFile: ImportCopy.textPermissionReason
        }
    }

    private struct Fact {
        let symbol: String
        let text: String
    }

    private var facts: [Fact] {
        let (kept, deleted) =
            switch permission {
            case .photos: (ImportCopy.photosNotKept, ImportCopy.photosDeletedByAnthropic)
            case .text, .textFile: (ImportCopy.textNotKept, ImportCopy.textDeletedByAnthropic)
            }
        var facts = [Fact(symbol: "lock", text: kept), Fact(symbol: "clock", text: deleted)]
        if let limit = model.reads.allowance?.limit {
            facts.append(Fact(symbol: "ticket", text: ImportCopy.freePlanReads(limit)))
        }
        facts.append(Fact(symbol: "person.2", text: ImportCopy.under18))
        return facts
    }

    private func allow() {
        let isStrayPress = returnKey.isStrayPress
        Task { await model.allowAI(isStrayPress: isStrayPress) }
    }
}
