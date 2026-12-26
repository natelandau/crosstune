import SwiftUI

/// A search field that is a part of a screen's content, with a button that empties it. Use it where
/// the search scrolls away with the list it searches. `listSearch` pins the system's own field
/// under the title.
package struct SearchField: View {
    package nonisolated static let clearSearch = "Clear Search"

    private let prompt: String
    @Binding private var query: String
    private let isFocused: FocusState<Bool>.Binding

    @ScaledMetric(relativeTo: .body) private var height = ControlMetrics.rowHeight

    package init(prompt: String, query: Binding<String>, isFocused: FocusState<Bool>.Binding) {
        self.prompt = prompt
        _query = query
        self.isFocused = isFocused
    }

    package var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $query)
                .contentMask()
                .textEntry(.search)
                .textFieldStyle(.plain)
                .focused(isFocused)
                .submitLabel(.search)
                .accessibilityAddTraits(.isSearchField)
                .onSubmit { isFocused.wrappedValue = false }
            if !query.isEmpty {
                Button(Self.clearSearch, systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.icon)
            }
        }
        .font(.body)
        .foregroundStyle(Palette.textPrimary)
        .padding(.leading, 12)
        .padding(.trailing, query.isEmpty ? 12 : 0)
        .frame(minHeight: height)
        .background(Palette.field, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { isFocused.wrappedValue = true }
        .keyboardFieldArea()
    }
}
