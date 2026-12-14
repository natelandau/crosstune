import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// The lists the tune is in, one outlined capsule each that opens the list, then a dashed
/// Add to List that opens the list picker, where a list's check takes the tune in or out.
struct TuneListButtons: View {
    let model: TuneModel
    let detail: TuneDetail
    /// Opens the list picker; nil leaves out Add to List.
    let onAddToList: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 6, lineSpacing: PageStyle.tokenLineGap(6)) {
                ForEach(detail.lists) { membership in
                    ListButton(model: model, membership: membership)
                }
                if let onAddToList {
                    Button(action: onAddToList) {
                        PropertyButtonFace(value: nil, name: TuneScreen.addToList)
                    }
                    .buttonStyle(.property)
                }
            }
            if let failure = model.failure(at: .lists) {
                FailureText(failure)
            }
        }
    }
}

/// A list the tune is in, as a button that opens it, with Remove in its context menu.
private struct ListButton: View {
    let model: TuneModel
    let membership: TuneMembership

    var body: some View {
        OpensList(listID: membership.list.id) { _ in
            PropertyButtonFace(value: membership.list.name, name: membership.list.name) {
                Image(systemName: Destination.lists.systemImage)
                    .foregroundStyle(.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .contextMenu { RemoveFromListButton(model: model, membership: membership) }
    }
}

/// "Date added: <date>", the quiet line that ends a tune's page or a recording's attributes.
struct AddedOn: View {
    let date: Date
    /// Where it ends the page rather than the recording's attributes, under a hairline.
    var endsPage = false

    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        VStack(alignment: .leading, spacing: PageStyle.headingGap) {
            if endsPage {
                Rectangle().fill(Palette.border).frame(height: 1)
            }
            Text(AttributeCopy.addedOn(date, locale: locale, timeZone: timeZone))
                .font(.platform(.caption))
                .foregroundStyle(.textSecondary)
        }
    }
}
