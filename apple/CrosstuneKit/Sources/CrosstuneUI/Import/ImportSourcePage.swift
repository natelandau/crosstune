import CrosstuneDesign
import SwiftUI

/// The first page of an import: every place that the person can bring tunes from.
struct ImportSourcePage: View {
    let model: ImportModel

    #if os(macOS)
        // The sheet's subtitle holds the intro, and its footer the help.
        var body: some View {
            MacFormScroll {
                if let note = model.sourcesNote {
                    ImportNote(text: note, model: model)
                }
                MacFormSection {
                    ForEach(ImportSourceChoice.large) { choice in
                        ImportSourceRow(choice: choice, model: model)
                    }
                }
                Text(ImportCopy.dropNote)
                    .font(MacStyle.secondary)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    #else
        @Environment(\.windowIsRegular) private var windowIsRegular

        var body: some View {
            GroupedForm {
                Section {
                    Text(ImportCopy.sourceIntro)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowInsets(.horizontal, 0)
                        .listRowBackground(Color.clear)
                }
                if let note = model.sourcesNote {
                    ImportNoteSection(ImportNote(text: note, model: model))
                }
                ForEach(groups, id: \.first?.id) { choices in
                    Section {
                        ForEach(choices) { choice in
                            ImportSourceRow(choice: choice, model: model)
                        }
                    }
                }
                Section {
                    ImportHelp(label: ImportCopy.helpWithImporting, destination: ImportCopy.helpURL)
                } header: {
                    if windowIsRegular {
                        Text(ImportCopy.dropNote)
                            .font(.platform(.footnote))
                            .foregroundStyle(.textSecondary)
                    }
                }
            }
        }

        private var groups: [[ImportSourceChoice]] {
            windowIsRegular ? [ImportSourceChoice.large] : ImportSourceChoice.compact
        }
    #endif
}

/// A row of the source page, in its words for one layout.
private struct ImportSourceChoice: Identifiable {
    let source: ImportSource
    let symbol: String
    let label: String
    let detail: String
    /// What the page of the photos opens with.
    var picker: PhotoPicker?

    var id: String { label }

    /// In their groups, in a compact window.
    @MainActor static let compact: [[Self]] = [
        (PhotoPicker.hasCamera ? [takePhoto] : []) + [choosePhotos],
        [googleSheets],
        [
            Self(source: .paste, symbol: pasteSymbol, label: ImportCopy.paste, detail: ImportCopy.pasteDetail),
            Self(
                source: .playlistLink, symbol: linkSymbol, label: ImportCopy.playlistLink,
                detail: ImportCopy.playlistLinkDetail),
            Self(source: .file, symbol: fileSymbol, label: ImportCopy.chooseFile, detail: ImportCopy.fileDetail),
        ],
    ]

    /// One group, on the Mac and in a regular window.
    static let large: [Self] = [
        Self(source: .photos, symbol: "photo", label: ImportCopy.photos, detail: ImportCopy.photosDetail),
        googleSheets,
        Self(source: .paste, symbol: pasteSymbol, label: ImportCopy.paste, detail: ImportCopy.pasteDetailLarge),
        Self(
            source: .playlistLink, symbol: linkSymbol, label: ImportCopy.playlistLink,
            detail: ImportCopy.playlistLinkDetailLarge),
        Self(source: .file, symbol: fileSymbol, label: ImportCopy.file, detail: ImportCopy.fileDetail),
    ]

    private static let takePhoto = Self(
        source: .photos, symbol: "camera", label: ImportCopy.takePhoto, detail: ImportCopy.takePhotoDetail,
        picker: .camera)
    private static let choosePhotos = Self(
        source: .photos, symbol: "photo", label: ImportCopy.choosePhotos, detail: ImportCopy.choosePhotosDetail,
        picker: .library)
    private static let googleSheets = Self(
        source: .googleSheets, symbol: ImportSourceIcon.googleSheets, label: ImportCopy.googleSheets,
        detail: ImportCopy.googleSheetsDetail)
    private static let pasteSymbol = "list.clipboard"
    private static let linkSymbol = "link"
    private static let fileSymbol = "doc.text"
}

private struct ImportSourceRow: View {
    let choice: ImportSourceChoice
    let model: ImportModel

    var body: some View {
        DisclosureRowButton(action: choose) {
            HStack(spacing: 12) {
                ImportSourceIcon(symbol: choice.symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.label)
                        .font(PageStyle.body)
                    Text(isComingSoon ? ImportCopy.googleSheetsComingSoon : choice.detail)
                        .font(PageStyle.secondary)
                        .foregroundStyle(.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
        .dimmedWhenDisabled(!model.canChoose(choice.source))
    }

    private var isComingSoon: Bool { choice.source == .googleSheets && !model.hasGoogleSheets }

    private func choose() { model.choose(choice.source, with: choice.picker) }
}

/// A source's glyph on a tinted tile, which grows with the text around it.
struct ImportSourceIcon: View {
    nonisolated static let googleSheets = "tablecells"

    private let symbol: String
    private let isLarge: Bool

    @Environment(\.colorScheme) private var scheme
    @ScaledMetric private var size: CGFloat

    /// A large one stands over the text of a source's own page, and the others in a row.
    init(symbol: String, isLarge: Bool = false) {
        self.symbol = symbol
        self.isLarge = isLarge
        _size = ScaledMetric(wrappedValue: isLarge ? PageStyle.largeSourceTileSize : PageStyle.sourceTileSize)
    }

    var body: some View {
        Image(systemName: symbol)
            .font(isLarge ? .system(size: size / 2) : PageStyle.body)
            .foregroundStyle(Palette.accent)
            .frame(width: size, height: size)
            .background(Palette.tint(scheme), in: .rect(cornerRadius: size / 4))
            .accessibilityHidden(true)
    }
}
