import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// Where the person gives the link to a playlist.
struct PlaylistPage: View {
    @Bindable var model: ImportModel
    let returnKey: HeldReturnKey

    @FocusState private var isLinkFocused: Bool

    #if os(macOS)
        var body: some View {
            MacSourceLayout(intro: ImportCopy.playlistLinkDetailLarge, guide: .playlist) {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(ImportCopy.playlistLink)
                            .font(MacStyle.body)
                            .foregroundStyle(Palette.textPrimary)
                            .accessibilityHidden(true)
                        field
                    }
                    if let note = model.playlistNote {
                        ImportNote(text: note)
                    }
                }
            }
            .onAppear { isLinkFocused = true }
        }
    #else
        @Environment(\.windowIsRegular) private var windowIsRegular

        var body: some View {
            GroupedForm {
                if windowIsRegular {
                    Section {
                        Text(ImportCopy.playlistLinkDetailLarge)
                            .fixedSize(horizontal: false, vertical: true)
                            .listRowInsets(.horizontal, 0)
                            .listRowBackground(Color.clear)
                    }
                }
                Section(ImportCopy.playlistLink) { field }
                if let note = model.playlistNote {
                    ImportNoteSection(ImportNote(text: note))
                }
                Section {
                    if windowIsRegular {
                        HowItWorks(guide: .playlist)
                    } else {
                        whereToFindTheLink
                        ImportHelp(label: ImportCopy.helpWithPlaylists, destination: ImportCopy.playlistsHelpURL)
                    }
                }
            }
            .onAppear { isLinkFocused = true }
        }

        private var whereToFindTheLink: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(ImportCopy.whereToFindTheLink)
                    .fontWeight(.semibold)
                    .accessibilityAddTraits(.isHeader)
                ForEach(ImportCopy.whereToFindTheLinkOf, id: \.service) { service, step in
                    Text("\(Text(service).fontWeight(.semibold)) \(step)")
                }
            }
            .font(PageStyle.body)
            .foregroundStyle(.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)
        }
    #endif

    private var field: some View {
        // The gray of the placeholder on the page of the pasted text.
        let prompt = Text(ImportCopy.playlistPlaceholder).foregroundStyle(.textSecondary)
        return TextField(ImportCopy.playlistLink, text: $model.playlist, prompt: prompt)
            .contentMask()
            .textEntry(.url)
            #if os(macOS)
                .labelsHidden()
                .textFieldStyle(.macField(leadingSymbol: "link"))
                // The field's style leaves the placeholder as its name.
                .accessibilityLabel(ImportCopy.playlistLink)
            #else
                .submitLabel(.continue)
                .onSubmit {
                    let isStrayPress = returnKey.isStrayPress
                    Task { await model.continueToNextPage(isStrayPress: isStrayPress) }
                }
            #endif
            .characterLimit(Vocabulary.Limits.Link.url, text: $model.playlist)
            .autocorrectionDisabled()
            .focused($isLinkFocused)
            .announces(model.spokenPlaylistNote)
    }
}
