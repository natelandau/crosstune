import SwiftUI

/// A card's words over its two answers. On iPhone and iPad the answers stack at full width, the
/// first filled and the second a text button; on the Mac they sit in a row under the words, each
/// at its natural width, the second outlined so it reads apart from the card's tint.
package struct AccountOfferLayout<Words: View>: View {
    private let words: Words
    private let firstTitle: String
    private let firstAction: () -> Void
    private let secondTitle: String
    private let secondAction: () -> Void

    package init(
        firstTitle: String, firstAction: @escaping () -> Void, secondTitle: String,
        secondAction: @escaping () -> Void, @ViewBuilder words: () -> Words
    ) {
        self.words = words()
        self.firstTitle = firstTitle
        self.firstAction = firstAction
        self.secondTitle = secondTitle
        self.secondAction = secondAction
    }

    package var body: some View {
        #if os(macOS)
            VStack(alignment: .leading, spacing: Self.stackSpacing) {
                words
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: Self.macAnswerSpacing) {
                    Button(firstTitle, action: firstAction).buttonStyle(.macPrimary)
                    Button(secondTitle, action: secondAction).buttonStyle(.mac(.outlined))
                }
            }
        #else
            VStack(alignment: .leading, spacing: Self.stackSpacing) {
                words
                    .frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 4) {
                    Button(firstTitle, action: firstAction).buttonStyle(.filled)
                    Button(secondTitle, action: secondAction).buttonStyle(.text)
                        // The whole width answers a tap, as the filled button over it does.
                        .environment(\.libraryButtonFillsWidth, true)
                }
                .controlSize(.large)
            }
        #endif
    }

    private static var stackSpacing: CGFloat { 12 }
    #if os(macOS)
        private static var macAnswerSpacing: CGFloat { 8 }
    #endif
}
