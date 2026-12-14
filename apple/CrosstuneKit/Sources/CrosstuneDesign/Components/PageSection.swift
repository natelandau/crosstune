import SwiftUI

/// One section of a document page: a plain heading with its controls trailing, then the
/// content, with no card around either.
/// Given `onOpen`, the heading is a button with a chevron that opens the section's content in
/// full, such as a reader.
package struct PageSection<Content: View, Accessory: View>: View {
    package let title: String
    package let onOpen: (() -> Void)?
    package let accessory: Accessory
    package let content: Content

    package init(
        _ title: String, onOpen: (() -> Void)? = nil, @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.onOpen = onOpen
        self.accessory = accessory()
        self.content = content()
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: PageStyle.headingGap) {
            HStack(spacing: 8) {
                if let onOpen {
                    opener(onOpen)
                } else {
                    heading
                }
                Spacer(minLength: 0)
                accessory
                    .menuIndicator(.hidden)
                    // The Mac's heading actions are glyphs, drawn as icon buttons so they read
                    // as actions; iPhone and iPad name theirs in words.
                    #if os(macOS)
                        .iconButtonMenuAppearance()
                    #else
                        .textButtonMenuAppearance()
                    #endif
                    .fixedSize()
            }
            // A heading keeps the same height with or without its controls, so the rhythm
            // between sections holds.
            .frame(minHeight: PageStyle.headingControlHeight)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        Text(title)
            .font(PageStyle.sectionHeading)
            .accessibilityAddTraits(.isHeader)
    }

    private func opener(_ onOpen: @escaping () -> Void) -> some View {
        Button(action: onOpen) {
            HStack(spacing: 6) {
                heading
                Image(systemName: "chevron.right")
                    .font(PageStyle.secondary.weight(.semibold))
                    .foregroundStyle(.textSecondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: PageStyle.headingControlHeight)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // The button merges its label, which drops the heading's own trait.
        .accessibilityAddTraits(.isHeader)
    }
}

extension PageSection where Accessory == EmptyView {
    package init(_ title: String, onOpen: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, onOpen: onOpen, accessory: { EmptyView() }, content: content)
    }
}
