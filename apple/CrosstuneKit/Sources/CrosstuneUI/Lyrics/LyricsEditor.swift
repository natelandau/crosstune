import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// The whole lyrics body, on a page of its own, for the lyrics reader's Edit.
struct LyricsEditor: View {
    @Binding var lyrics: String

    @FocusState private var focused: Bool
    @State private var selection: TextSelection?

    var body: some View {
        // The field scrolls its own text once it reaches the keyboard, so the cursor stays in
        // view while the lyrics grow; an outer scroll view would leave it under the keyboard.
        VStack(spacing: 0) {
            TextField(
                TuneFieldLabels.lyrics, text: $lyrics, selection: $selection,
                prompt: Text(TuneFieldLabels.lyricsPlaceholder), axis: .vertical
            )
            .contentMask()
            .textEntry(.prose)
            .labelsHidden()
            .characterLimit(Vocabulary.Limits.Tune.lyrics, text: $lyrics)
            .textFieldStyle(.filledMultiline)
            .focused($focused)
            .layoutPriority(1)
            // The page under short lyrics is part of the editor, so a tap there types after them.
            // It sits below the field, so a tap in the text places the cursor where it lands.
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
                .onTapGesture {
                    selection = TextSelection(insertionPoint: lyrics.endIndex)
                    focused = true
                }
                .keyboardFieldArea()
                .accessibilityHidden(true)
        }
        .padding(.horizontal)
        .navigationTitle(TuneFieldLabels.lyrics)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            // Focus alone puts the cursor at the end, which scrolls long lyrics past their first line.
            selection = TextSelection(insertionPoint: lyrics.startIndex)
            focused = true
        }
    }
}
