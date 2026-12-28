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
                Section {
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
            if model.isReading {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }
}
