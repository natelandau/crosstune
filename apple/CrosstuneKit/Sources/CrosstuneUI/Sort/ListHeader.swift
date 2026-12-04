import CrosstuneDesign
import SwiftUI

/// The line above a list that says how many rows it holds and, at its trailing edge, how they are
/// ordered. It is a row of the list, so it scrolls with the rows it describes and the order reads
/// as a fact about them rather than a screen-wide setting.
struct ListHeader<Sort: SortKind>: View {
    let count: String
    /// Nil while there is nothing to reorder, such as during selection.
    var choice: Binding<SortChoice<Sort>>?
    /// A link right after the count about where every row is kept.
    var note: ListHeaderNote?

    var body: some View {
        // At the largest text sizes they no longer share a line, and each drops below the last.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                countText
                noteButton
                Spacer(minLength: 8)
                sort
            }
            VStack(alignment: .leading, spacing: 4) {
                countText
                noteButton
                sort
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: PageStyle.listHeaderHeight)
    }

    private var countText: some View {
        Text(count)
            #if os(macOS)
                .font(MacStyle.secondary.weight(.medium))
                .foregroundStyle(Palette.textSecondary)
            #else
                .font(.footnote)
                .foregroundStyle(.textSecondary)
            #endif
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var noteButton: some View {
        if let note {
            Button(note.label, action: note.action)
                .buttonStyle(.text)
                .controlSize(.small)
        }
    }

    @ViewBuilder private var sort: some View {
        if let choice { SortMenu(choice: choice) }
    }
}

/// A link beside a list's count, such as where its rows are kept, that opens more about it.
struct ListHeaderNote {
    let label: String
    let action: () -> Void
}
