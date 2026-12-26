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
    /// A second count at the trailing edge, in place of the sort, that opens the rows it counts.
    var trailing: ListHeaderNote?

    var body: some View {
        // At the largest text sizes they no longer share a line, and each drops below the last.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                countText
                noteButton
                Spacer(minLength: 8)
                sort
                trailingButton
            }
            VStack(alignment: .leading, spacing: 4) {
                countText
                noteButton
                sort
                trailingButton
            }
            // The trailing button makes the lines fill the row's height, with no space over them.
            .padding(.top, trailing == nil ? 0 : 6)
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

    @ViewBuilder private var trailingButton: some View {
        if let trailing {
            Button(action: trailing.action) {
                ListHeaderNoteLabel(note: trailing)
                    #if os(macOS)
                        .font(MacStyle.secondary.weight(.medium))
                        .foregroundStyle(Palette.textSecondary)
                    #else
                        .font(.footnote)
                        .foregroundStyle(.textSecondary)
                    #endif
                    .frame(minHeight: PageStyle.lineButtonHeight)
                    .contentShape(.rect)
            }
            .buttonStyle(.labelOnly)
        }
    }
}

/// A link beside a list's count, such as where its rows are kept, that opens more about it.
struct ListHeaderNote {
    let label: String
    let action: () -> Void
}

/// The words of a note that opens the rows it counts, with the chevron that says so. The button
/// around it sets the type.
struct ListHeaderNoteLabel: View {
    let note: ListHeaderNote

    var body: some View {
        HStack(spacing: 4) {
            Text(note.label)
                .monospacedDigit()
                .multilineTextAlignment(.leading)
            Image(systemName: "chevron.right")
                .imageScale(.small)
                .foregroundStyle(.textSecondary)
                .accessibilityHidden(true)
        }
    }
}
