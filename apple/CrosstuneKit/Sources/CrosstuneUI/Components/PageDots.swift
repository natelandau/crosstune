import CrosstuneDesign
import SwiftUI

/// A dot per page of a paged screen, such as a walkthrough or a carousel. The current dot is wider
/// as well as darker, so the current page never reads by color alone.
struct PageDots<Page: Hashable>: View {
    let pages: [Page]
    let current: Page
    /// Where a page sits among the pages, as VoiceOver reads it.
    let label: (Page) -> String
    /// Opens a page. With it, each dot is a button VoiceOver reads by `label`; without it, the
    /// dots read as one element, by the current page's `label`.
    var show: ((Page) -> Void)?

    @Environment(\.spacing) private var spacing

    private static var dotSize: CGFloat { 8 }
    private static var currentDotWidth: CGFloat { 18 }
    /// The square each dot's button takes, larger than the dot so it is easier to hit.
    private static var target: CGFloat { 20 }

    var body: some View {
        if let show {
            HStack(spacing: 0) {
                ForEach(pages, id: \.self) { page in
                    Button {
                        show(page)
                    } label: {
                        dot(page)
                            .frame(width: Self.target, height: Self.target)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(label(page))
                    .accessibilityAddTraits(page == current ? .isSelected : [])
                }
            }
        } else {
            HStack(spacing: spacing.stackGap) {
                ForEach(pages, id: \.self, content: dot)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label(current))
        }
    }

    private func dot(_ page: Page) -> some View {
        let isCurrent = page == current
        return Capsule()
            .fill(isCurrent ? Palette.textPrimary : Palette.textSecondary)
            .frame(width: isCurrent ? Self.currentDotWidth : Self.dotSize, height: Self.dotSize)
    }
}
