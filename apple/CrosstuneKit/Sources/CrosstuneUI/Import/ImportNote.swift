import CrosstuneDesign
import SwiftUI

/// Says why something cannot be read now, with what the person can do about it.
struct ImportNote: View {
    let text: String
    /// Leads to more reads. Nil when Premium would not help.
    var getPremium: (() -> Void)?
    /// Reads the same again. Nil when that would not help.
    var tryAgain: (() -> Void)?
    /// Goes on with the tunes that were read. Nil when there are none.
    var goOn: (label: String, action: () -> Void)?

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
                if premium != nil, let getPremium {
                    Button(ImportCopy.getPremium, action: getPremium)
                        .buttonStyle(.tinted)
                }
                if tryAgain != nil || goOn != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { readButtons }
                        VStack(alignment: .leading, spacing: 12) { readButtons }
                    }
                }
            }
        }
        .padding(PageStyle.startCardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tintedCard(cornerRadius: PageStyle.surfaceRadius)
    }

    @ViewBuilder private var readButtons: some View {
        if let tryAgain {
            Button(ImportCopy.tryAgain, action: tryAgain)
                .buttonStyle(.tinted)
        }
        if let goOn {
            Button(goOn.label, action: goOn.action)
                .buttonStyle(.tinted)
        }
    }
}

extension ImportNote {
    /// Says why photos, and maybe other sources, cannot be read now.
    init(text: String, model: ImportModel) {
        self.init(
            text: text, getPremium: model.canGetMoreReads ? { model.requestPremium() } : nil,
            tryAgain: model.canRetryPhotos ? { model.retryPhotos() } : nil)
    }
}

extension View {
    /// Tells a screen reader of a note that comes while the page shows. Put it on a view that stays
    /// when the note comes and goes.
    func announces(_ note: String?) -> some View {
        onChange(of: note) { _, note in
            if let note { AccessibilityNotification.Announcement(note).post() }
        }
    }
}

/// An ``ImportNote`` as a group of its own in a form of the import.
struct ImportNoteSection: View {
    let note: ImportNote

    init(_ note: ImportNote) {
        self.note = note
    }

    var body: some View {
        #if os(macOS)
            note
        #else
            Section {
                note
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        #endif
    }
}
