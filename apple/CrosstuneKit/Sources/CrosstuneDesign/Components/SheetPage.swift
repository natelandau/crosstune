import SwiftUI

#if !os(macOS)
    /// An iPhone or iPad sheet that reads as a page: its title, then `content`, scrolling, inside
    /// the sheet's standard top and side margins. Its actions pin under it through
    /// `sheetActions`. A Mac sheet is a `MacSheet`, which keeps its own margins.
    package struct SheetPage<Content: View>: View {
        private let title: String
        private let content: Content

        @Environment(\.spacing) private var spacing

        package init(title: String, @ViewBuilder content: () -> Content) {
            self.title = title
            self.content = content()
        }

        package var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: spacing.sectionGap) {
                    Text(title)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                        .fixedSize(horizontal: false, vertical: true)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, spacing.sectionGap)
                // Clear of the sheet's grabber, which a page under no navigation bar sits right under.
                .padding(.top, spacing.sectionGap + spacing.stackGap)
                .padding(.bottom, spacing.sectionGap)
            }
        }
    }
#endif
