import CrosstuneDesign
import SwiftUI

/// Says why some sources or photos cannot be read now, with the way to more reads when Premium
/// gives them.
struct ImportNote: View {
    let text: String
    let model: ImportModel

    @Environment(\.premium) private var premium

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(Palette.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                Text(text)
                    .font(PageStyle.secondary)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if premium != nil, model.canGetMoreReads {
                    Button(ImportCopy.getPremium, action: model.requestPremium)
                        .buttonStyle(.tinted)
                }
                if model.canRetryPhotos {
                    Button(ImportCopy.tryAgain, action: model.retryPhotos)
                        .buttonStyle(.tinted)
                }
            }
        }
        .padding(PageStyle.startCardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tintedCard(cornerRadius: PageStyle.surfaceRadius)
    }
}
