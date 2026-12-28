import CrosstuneDesign
import SwiftUI

/// How the import from one source goes, for its page in a large window.
struct SourceGuide {
    let steps: [String]
    let tip: String
    let helpLabel: String
    let helpURL: URL

    static let photos = SourceGuide(
        steps: ImportCopy.photosSteps, tip: ImportCopy.photosTip, helpLabel: ImportCopy.helpWithPhotos,
        helpURL: ImportCopy.photosHelpURL)
    static let paste = SourceGuide(
        steps: ImportCopy.pasteSteps, tip: ImportCopy.pasteTip, helpLabel: ImportCopy.helpWithPasting,
        helpURL: ImportCopy.pasteHelpURL)
    static let sheets = SourceGuide(
        steps: ImportCopy.sheetsSteps, tip: ImportCopy.sheetsTip, helpLabel: ImportCopy.helpWithSheets,
        helpURL: ImportCopy.sheetsHelpURL)
    static let playlist = SourceGuide(
        steps: ImportCopy.playlistSteps, tip: ImportCopy.playlistTip, helpLabel: ImportCopy.helpWithPlaylists,
        helpURL: ImportCopy.playlistsHelpURL)
    static let file = SourceGuide(
        steps: ImportCopy.fileSteps, tip: ImportCopy.fileTip, helpLabel: ImportCopy.helpWithFiles,
        helpURL: ImportCopy.filesHelpURL)
}

/// The numbered steps of a ``SourceGuide``, with its tip and its link to the help.
struct HowItWorks: View {
    let guide: SourceGuide

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(ImportCopy.howItWorks)
                .font(PageStyle.body.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            ForEach(guide.steps.enumerated(), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "\(index + 1).")
                        .monospacedDigit()
                        .foregroundStyle(.textSecondary)
                    Text(step)
                }
                .accessibilityElement(children: .combine)
            }
            Text(guide.tip)
                .font(PageStyle.secondary)
                .foregroundStyle(.textSecondary)
            ImportHelp(label: guide.helpLabel, destination: guide.helpURL)
        }
        .font(PageStyle.body)
        .foregroundStyle(.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if os(macOS)
    /// Marks an area of a source's page that takes dropped files.
    struct DropAreaSymbol: View {
        var body: some View {
            Image(systemName: "tray.and.arrow.up")
                .font(MacStyle.dropAreaSymbol)
                .foregroundStyle(Palette.accent)
                .accessibilityHidden(true)
        }
    }

    /// A source's page on the Mac: what the person gives, and beside it how the import goes. It fills
    /// the sheet down to its buttons.
    struct MacSourceLayout<Content: View>: View {
        private let intro: String
        private let guide: SourceGuide
        private let content: Content

        init(intro: String, guide: SourceGuide, @ViewBuilder content: () -> Content) {
            self.intro = intro
            self.guide = guide
            self.content = content()
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(intro)
                    .font(MacStyle.body)
                    .foregroundStyle(Palette.textSecondary)
                HStack(alignment: .top, spacing: 24) {
                    // Each column is a group, or a screen reader goes back and forth between their lines.
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .accessibilityElement(children: .contain)
                    HowItWorks(guide: guide)
                        .frame(width: MacStyle.guideWidth)
                        .accessibilityElement(children: .contain)
                }
            }
            .padding(.horizontal, MacStyle.sheetMargin)
            .padding(.top, 4)
            .padding(.bottom, MacStyle.sheetMargin)
        }
    }
#endif
