import CrosstuneDesign
import SwiftUI

/// Where the person pastes a list, the cells of a spreadsheet, or links.
struct PastePage: View {
    @Bindable var model: ImportModel

    @FocusState private var isTextFocused: Bool

    #if os(macOS)
        var body: some View {
            // Not in a scroll view, so the editor fills the sheet down to its buttons.
            MacSourceLayout(intro: ImportCopy.pasteIntro, guide: .paste) {
                MacTextArea(
                    ImportCopy.pasteLabel, text: $model.text, placeholder: ImportCopy.pastePlaceholderLarge,
                    minLines: 11
                )
                .contentMask()
                .focused($isTextFocused)
                .frame(maxHeight: .infinity)
                // The text being read stays the one on screen.
                .disabled(model.isReading)
                .overlay(alignment: .bottomTrailing) {
                    if model.isReading {
                        SourceReadProgress(label: ImportCopy.readingText)
                            .padding(12)
                    }
                }
            }
            .onAppear { isTextFocused = true }
        }
    #else
        @Environment(\.windowIsRegular) private var windowIsRegular

        var body: some View {
            GroupedForm {
                Section {
                    TextEditor(text: $model.text)
                        .contentMask()
                        .textEntry(.prose)
                        // Text starts where the placeholder does, whatever script it is in.
                        .multilineTextAlignment(strategy: .layoutBased)
                        .focused($isTextFocused)
                        .frame(minHeight: 200)
                        .accessibilityLabel(ImportCopy.pasteLabel)
                        // The text being read stays the one on screen.
                        .disabled(model.isReading)
                        .overlay(alignment: .topLeading) {
                            if model.text.isEmpty {
                                Text(windowIsRegular ? ImportCopy.pastePlaceholderLarge : ImportCopy.pastePlaceholder)
                                    .foregroundStyle(.textSecondary)
                                    // The text editor's own text inset, so the placeholder sits where typing starts.
                                    .padding(.top, 8)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                } header: {
                    Text(ImportCopy.pasteLabel)
                } footer: {
                    Text(windowIsRegular ? ImportCopy.pasteIntro : ImportCopy.pasteNote)
                }
                Section {
                    if windowIsRegular {
                        HowItWorks(guide: .paste)
                    } else {
                        ImportHelp(label: ImportCopy.helpWithPasting, destination: ImportCopy.pasteHelpURL)
                    }
                }
            }
            .onAppear { isTextFocused = true }
        }
    #endif
}
