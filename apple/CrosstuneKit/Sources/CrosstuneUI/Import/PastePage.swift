import CrosstuneDesign
import SwiftUI

/// Where the person pastes a list, or fills it from a text file.
struct PastePage: View {
    @Bindable var model: ImportModel
    /// Shows the file picker.
    let pickFile: () -> Void

    @FocusState private var isTextFocused: Bool

    #if os(macOS)
        var body: some View {
            // Not in a scroll view, so the editor fills the sheet down to its buttons.
            VStack(alignment: .leading, spacing: 12) {
                MacTextArea(
                    ImportCopy.pasteLabel, text: $model.text, placeholder: ImportCopy.pastePlaceholder, minLines: 11
                )
                .contentMask()
                .focused($isTextFocused)
                .frame(maxHeight: .infinity)
                // The text being read stays the one on screen.
                .disabled(model.isReading)
                HStack(spacing: 16) {
                    Button(ImportCopy.chooseFileButton, action: pickFile)
                        .buttonStyle(.macSecondary)
                        .disabled(!model.canOpenFiles)
                    ImportHelp(label: ImportCopy.whatCanIPaste, destination: ImportCopy.helpURL)
                }
            }
            .padding(.horizontal, MacStyle.sheetMargin)
            .padding(.top, 4)
            .padding(.bottom, MacStyle.sheetMargin)
            .onAppear { isTextFocused = true }
        }
    #else
        var body: some View {
            GroupedForm {
                Section(ImportCopy.pasteLabel) {
                    TextEditor(text: $model.text)
                        .contentMask()
                        .textEntry(.prose)
                        .focused($isTextFocused)
                        .frame(minHeight: 200)
                        .accessibilityLabel(ImportCopy.pasteLabel)
                        // The text being read stays the one on screen.
                        .disabled(model.isReading)
                        .overlay(alignment: .topLeading) {
                            if model.text.isEmpty {
                                Text(ImportCopy.pastePlaceholder)
                                    .foregroundStyle(.textSecondary)
                                    // The text editor's own text inset, so the placeholder sits where typing starts.
                                    .padding(.top, 8)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                }
                Section {
                    Button(ImportCopy.chooseFileButton, action: pickFile)
                        .disabled(!model.canOpenFiles)
                }
                Section {
                    ImportHelp(label: ImportCopy.whatCanIPaste, destination: ImportCopy.helpURL)
                }
            }
            .onAppear { isTextFocused = true }
        }
    #endif
}
