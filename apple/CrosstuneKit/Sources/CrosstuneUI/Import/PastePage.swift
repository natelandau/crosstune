import CrosstuneDesign
import SwiftUI

/// Where the person pastes a list, or fills it from a text file.
struct PastePage: View {
    @Bindable var model: ImportModel
    /// Shows the file picker.
    let pickFile: () -> Void

    #if os(macOS)
        @FocusState private var isTextFocused: Bool

        var body: some View {
            // Not in a scroll view, so the editor fills the sheet down to its buttons.
            VStack(alignment: .leading, spacing: 12) {
                if let failure = model.failure {
                    FailureText(failure)
                        .contentMask()
                }
                MacTextArea(
                    ImportCopy.pasteLabel, text: $model.text, placeholder: ImportCopy.pastePlaceholder, minLines: 11
                )
                .contentMask()
                .focused($isTextFocused)
                .frame(maxHeight: .infinity)
                // The text being read stays the one on screen.
                .disabled(model.isReading)
                HStack(spacing: 16) {
                    Button(ImportCopy.openFile, action: pickFile)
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
                if let failure = model.failure {
                    Section {
                        FailureText(failure)
                            .contentMask()
                    }
                }
                Section(ImportCopy.pasteLabel) {
                    TextEditor(text: $model.text)
                        .contentMask()
                        .textEntry(.prose)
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
                    Button(ImportCopy.openFile, action: pickFile)
                        .disabled(!model.canOpenFiles)
                }
                Section {
                    ImportHelp(label: ImportCopy.whatCanIPaste, destination: ImportCopy.helpURL)
                }
            }
        }
    #endif
}
