import CrosstuneDesign
import SwiftUI

/// Where the person chooses one Excel, CSV, or text file.
struct FilePage: View {
    let model: ImportModel
    /// Shows the file picker.
    let pickFile: () -> Void

    #if os(macOS)
        var body: some View {
            MacSourceLayout(intro: ImportCopy.fileIntro, guide: .file) {
                VStack(spacing: 12) {
                    DropAreaSymbol()
                    Text(ImportCopy.dropAFile)
                        .font(MacStyle.body.weight(.semibold))
                        .foregroundStyle(Palette.textPrimary)
                    Text(ImportCopy.fileKinds)
                        .font(MacStyle.secondary)
                        .foregroundStyle(Palette.textSecondary)
                    ChooseFileButton(model: model, pickFile: pickFile)
                        .buttonStyle(.macSecondary)
                }
                .multilineTextAlignment(.center)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    RoundedRectangle(cornerRadius: PageStyle.surfaceRadius)
                        .strokeBorder(Palette.borderStrong, style: PageStyle.dashedOutline)
                }
            }
        }
    #else
        @Environment(\.windowIsRegular) private var windowIsRegular

        var body: some View {
            GroupedForm {
                if windowIsRegular {
                    Section {
                        Text(ImportCopy.fileIntro)
                            .fixedSize(horizontal: false, vertical: true)
                            .listRowInsets(.horizontal, 0)
                            .listRowBackground(Color.clear)
                    }
                }
                Section {
                    if windowIsRegular {
                        Text(ImportCopy.dropAFile)
                            .font(PageStyle.body.weight(.semibold))
                    }
                    ChooseFileButton(model: model, pickFile: pickFile)
                } footer: {
                    Text(ImportCopy.fileKinds)
                }
                Section {
                    if windowIsRegular {
                        HowItWorks(guide: .file)
                    } else {
                        ImportHelp(label: ImportCopy.helpWithFiles, destination: ImportCopy.filesHelpURL)
                    }
                }
            }
        }
    #endif
}

/// Opens the file picker, and shows that the chosen file is read.
private struct ChooseFileButton: View {
    let model: ImportModel
    let pickFile: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(ImportCopy.chooseFileButton, action: pickFile)
                .disabled(!model.canOpenFiles)
            if model.isReading { SourceReadProgress(label: ImportCopy.readingFile) }
        }
    }
}

/// Shows that a file, one of its tabs, or a text is read, with no measure of how far that is.
struct SourceReadProgress: View {
    let label: String
    /// Whether the label is on screen too, for a read that fills a page of its own.
    var showsLabel = false

    var body: some View {
        if showsLabel {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text(label)
                    .font(PageStyle.body)
                    .foregroundStyle(.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        } else {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(label)
        }
    }
}
